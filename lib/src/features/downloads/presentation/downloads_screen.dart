import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/downloads/presentation/custom_download_folder_controller.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/common_widgets/tab_labels_fit.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/presentation/add_to_playlist_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/downloads/data/download_service.dart'
    show expectedDownloadBytes, isCacheQualityCompatible;
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/downloads/domain/download_failure_message.dart';
import 'package:navis/src/features/downloads/presentation/download_missing_section.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/downloads/data/android_saf_storage.dart';
import 'package:navis/src/features/downloads/data/download_directory_picker.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/presentation/download_reconciliation_screen.dart';
import 'package:navis/src/features/downloads/presentation/manual_download_matching_provider.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

/// Width from which Downloads uses the wide header and toolbar (touch ≥ 600).
const double _kDownloadsWideMin = kAdaptiveMediumWidth;

/// Page margin of the wide header, toolbar and lists (spacing spec §1).
double _downloadsGutter(double width) => width >= 1280
    ? 48
    : width >= kAdaptiveMediumWidth
    ? 32
    : 24;

class DownloadsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this)
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  /// Equal-share tabs while the labels fit, scrollable ones otherwise (large
  /// text on a narrow phone), so a label is never faded out.
  TabBar _narrowTabBar(
    BuildContext context,
    double width,
    List<String> labels,
    List<Widget> tabs,
  ) {
    final scrollable = !tabLabelsFit(context, labels, width, 32);
    return TabBar(
      controller: _tabController,
      isScrollable: scrollable,
      tabAlignment: scrollable ? TabAlignment.start : TabAlignment.fill,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerHeight: 0,
      tabs: tabs,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final tab = _tabController.index;
    final showSearch = tab != 2;
    final searchHint = tab == 0
        ? l10n.downloadsQueueSearchHint
        : l10n.downloadsSearchHint;
    final tabLabels = <String>[
      l10n.downloadsTabQueue,
      l10n.downloadsTabDownloaded,
      l10n.downloadsTabSettings,
    ];
    final tabs = <Widget>[for (final label in tabLabels) Tab(text: label)];
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = desktopMode || constraints.maxWidth >= _kDownloadsWideMin;
        final gutter = _downloadsGutter(constraints.maxWidth);
        return Scaffold(
          appBar: desktopMode
              ? null
              : AppBar(
                  automaticallyImplyLeading: !settingsInPane(context),
                  title: Text(l10n.downloadsTitle),
                  // Wide touch pages put the tabs under the title, left-aligned.
                  bottom: wide
                      ? null
                      : _narrowTabBar(
                          context,
                          constraints.maxWidth,
                          tabLabels,
                          tabs,
                        ),
                ),
          body: SettingsPageWidth(
            maxWidth: wide ? 1200 : null,
            child: Column(
              children: <Widget>[
                if (wide)
                  _DownloadsDesktopCommandStrip(
                    controller: _tabController,
                    tabs: tabs,
                    gutter: gutter,
                    showTitle: desktopMode,
                    searchController: _searchController,
                    showSearch: showSearch,
                    searchHint: searchHint,
                    query: _query,
                    onSearchChanged: (value) => setState(() => _query = value),
                    onClearSearch: _clearSearch,
                  )
                else if (showSearch)
                  ListFilterField(
                    pill: true,
                    controller: _searchController,
                    hint: searchHint,
                    onChanged: (value) => setState(() => _query = value),
                    onClear: _clearSearch,
                  ),
                ref
                    .watch(downloadFolderProblemProvider)
                    .when(
                      data: (problem) => problem == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: wide ? gutter - 16 : 0,
                              ),
                              child: _DownloadFolderHoldBanner(
                                problem: problem,
                              ),
                            ),
                      loading: () => const SizedBox.shrink(),
                      error: (_, _) => const SizedBox.shrink(),
                    ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: <Widget>[
                      _QueueTab(
                        query: _query,
                        onClearQuery: _clearSearch,
                        gutter: gutter,
                        // Phones keep the actions in a bar at the thumb.
                        bottomBar: !wide,
                      ),
                      _DownloadedTab(
                        query: _query,
                        onClearQuery: _clearSearch,
                        gutter: gutter,
                      ),
                      _DownloadSettingsTab(gutter: gutter),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The wide header: back arrow and headline (desktop), the tabs on their own
/// row, then the toolbar: search, and on the Queue tab its actions.
class _DownloadsDesktopCommandStrip extends StatelessWidget {
  const new({
    required this.controller,
    required this.tabs,
    required this.gutter,
    required this.showTitle,
    required this.searchController,
    required this.showSearch,
    required this.searchHint,
    required this.query,
    required this.onSearchChanged,
    required this.onClearSearch,
  });

  final TabController controller;
  final List<Widget> tabs;
  final double gutter;
  final bool showTitle;
  final TextEditingController searchController;
  final bool showSearch;
  final String searchHint;
  final String query;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final search = ListFilterField(
      controller: searchController,
      hint: searchHint,
      onChanged: onSearchChanged,
      onClear: onClearSearch,
      dense: true,
    );
    return Padding(
      key: showTitle
          ? const ValueKey<String>('downloadsDesktopCommandStrip')
          : null,
      padding: EdgeInsets.fromLTRB(gutter, showTitle ? 20 : 8, gutter, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (showTitle)
            Row(
              children: <Widget>[
                if (!settingsInPane(context)) ...<Widget>[
                  IconButton(
                    key: const ValueKey<String>('desktopDownloadsBackButton'),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    onPressed: () =>
                        NavService.back(context, fallback: AppRoutes.settings),
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    l10n.downloadsTitle,
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TabBar(
              controller: controller,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelPadding: const EdgeInsets.symmetric(horizontal: 14),
              tabs: tabs,
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !showSearch
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    // The field flexes and the last button ends on the
                    // measure edge; where they do not fit (large text, a
                    // narrow pane) the buttons go under the field.
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final stacked = constraints.maxWidth < 600 * scale;
                        if (controller.index != 0) return search;
                        final actions = _QueueActions(
                          query: query,
                          expanded: stacked,
                        );
                        return stacked
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  search,
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: actions,
                                  ),
                                ],
                              )
                            : Row(
                                children: <Widget>[
                                  Expanded(child: search),
                                  actions,
                                ],
                              );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

Future<void> _toggleCustomDownloadFolder(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  if (enabled) {
    await _pickCustomDownloadFolder(context, ref);
    return;
  }
  final path = ref.read(customDownloadFolderPathProvider);
  if (path == null || path.trim().isEmpty) {
    await _applyCustomDownloadFolder(context, ref, enabled: false);
    return;
  }
  final l10n = AppLocalizations.of(context)!;
  final confirm = await showConfirmDialog(
    context,
    title: l10n.downloadsCustomFolderDisableTitle,
    message: l10n.downloadsCustomFolderDisableConfirm,
    confirmLabel: l10n.downloadsCustomFolderDisableAction,
    confirmKey: const ValueKey<String>('downloadsCustomFolderDisableConfirm'),
  );
  if (!confirm || !context.mounted) return;
  await _applyCustomDownloadFolder(context, ref, enabled: false);
}

Future<void> _pickCustomDownloadFolder(
  BuildContext context,
  WidgetRef ref,
) async {
  final l10n = AppLocalizations.of(context)!;
  final selectedPath = await pickDownloadDirectory(
    title: l10n.downloadsCustomFolderChooseAction,
  );
  if (!context.mounted || selectedPath == null) {
    return;
  }
  await _applyCustomDownloadFolder(
    context,
    ref,
    enabled: true,
    path: selectedPath,
  );
}

/// Folder changes run in [customDownloadFolderControllerProvider], so they
/// finish (and fill Manual Matching) even if this tab is left mid-scan;
/// only the failure notice needs the tab to still be shown.
Future<void> _applyCustomDownloadFolder(
  BuildContext context,
  WidgetRef ref, {
  required bool enabled,
  String? path,
}) async {
  final controller = ref.read(customDownloadFolderControllerProvider.notifier);
  try {
    if (enabled && path != null) {
      await controller.choose(path);
    } else {
      await controller.disable();
    }
  } on Object catch (error) {
    AppLogger.warning('Download folder update failed: ${error.runtimeType}');
    if (!context.mounted) return;
    final l10n = AppLocalizations.of(context)!;
    AppNoticeMessenger.of(context).clearSnackBars();
    showAppNotice(
      context,
      message: error is FileSystemException
          ? l10n.downloadsCustomFolderError(error.message)
          : l10n.downloadsScanError,
      level: AppNoticeLevel.error,
    );
  }
}

String downloadFolderProblemMessage(
  AppLocalizations l10n,
  DownloadFolderProblem problem,
) => switch (problem) {
  DownloadFolderProblem.unset => l10n.downloadsFolderHoldUnset,
  DownloadFolderProblem.missing => l10n.downloadsFolderHoldMissing,
  DownloadFolderProblem.inaccessible => l10n.downloadsFolderHoldInaccessible,
  DownloadFolderProblem.noSpace => l10n.downloadsFolderHoldNoSpace,
};

class _DownloadFolderHoldBanner extends ConsumerWidget {
  const new({required this.problem});
  final DownloadFolderProblem problem;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final busy = ref.watch(customDownloadFolderControllerProvider).busy;
    // The extra 4 dp on each side brings StatusCard's 12 dp inset to the
    // 16 dp edge of the search field and the list.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: StatusCard(
        key: const ValueKey<String>('downloadsFolderHoldBanner'),
        glyph: Icon(
          Icons.folder_off_outlined,
          size: 24,
          color: NavisTokens.of(context).quietWarningAccent,
        ),
        title: downloadFolderProblemMessage(l10n, problem),
        footer: Wrap(
          spacing: 8,
          children: [
            TextButton(
              // No start padding, so the label lines up with the title.
              style: TextButton.styleFrom(
                padding: const EdgeInsetsDirectional.fromSTEB(0, 8, 12, 8),
              ),
              onPressed: busy
                  ? null
                  : () => _pickCustomDownloadFolder(context, ref),
              child: Text(l10n.downloadsFolderHoldChoose),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => _toggleCustomDownloadFolder(context, ref, false),
              child: Text(l10n.downloadsFolderHoldUseAppStorage),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Queue tab — shows pending / active / failed downloads
// ---------------------------------------------------------------------------

/// The queue items matching [query] by title or artist.
List<DownloadQueueTableData> _filterQueue(
  WidgetRef ref,
  List<DownloadQueueTableData> items,
  String query,
) {
  if (query.isEmpty) return items;
  final songsById =
      ref.watch(downloadRelatedSongsProvider).asData?.value ??
      const <String, SongsTableData>{};
  final needle = normalizeSearchText(query);
  return items
      .where((item) {
        final song = item.songId == null ? null : songsById[item.songId];
        return searchTextMatches(needle, [
          song?.title ?? item.songId,
          song?.artistName,
        ]);
      })
      .toList(growable: false);
}

/// Pause/Resume, Retry (only with failed items) and Clear for the Queue tab:
/// in the wide toolbar after the search field, on a phone in a bar at the
/// thumb. [expanded] gives the buttons an equal share of the row.
class _QueueActions extends ConsumerWidget {
  const new({required this.query, required this.expanded, this.bar = false});

  final String query;
  final bool expanded;

  /// The phone's bottom bar: text buttons instead of tonal ones.
  final bool bar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final items = ref.watch(downloadQueueProvider).asData?.value;
    if (items == null) return const SizedBox.shrink();
    final filtered = _filterQueue(ref, items, query);
    final hasFailed = filtered.any((i) => i.status == DownloadStatus.failed);
    if (filtered.isEmpty && !hasFailed) return const SizedBox.shrink();
    final paused = ref.watch(downloadsPausedProvider).asData?.value ?? false;

    Future<void> clearQueue() async {
      final confirmed = await showConfirmDialog(
        context,
        title: l10n.downloadsClearQueue,
        message: l10n.downloadsClearQueueConfirm,
        confirmLabel: l10n.downloadsClearQueue,
      );
      if (!confirmed) return;
      await ref.read(downloadServiceProvider).clearQueue();
    }

    Widget button({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onPressed,
      String? tooltip,
    }) {
      // Shrinks rather than ellipsizes ("Resume" at 360 dp and 1.3x text).
      final text = FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label, maxLines: 1),
      );
      final Widget child = bar
          ? TextButton.icon(
              key: key,
              onPressed: onPressed,
              icon: Icon(icon),
              label: text,
            )
          : FilledButton.tonalIcon(
              key: key,
              style: NavisColorStyleData.tonalStyleOf(context).copyWith(
                padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
                  EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
              onPressed: onPressed,
              icon: Icon(icon),
              label: text,
            );
      final tipped = tooltip == null
          ? child
          : Tooltip(message: tooltip, child: child);
      return expanded ? Expanded(child: tipped) : tipped;
    }

    final buttons = <Widget>[
      button(
        key: const ValueKey<String>('downloadsPauseToggle'),
        icon: paused ? Icons.play_arrow : Icons.pause,
        label: paused ? l10n.downloadsResumeAll : l10n.downloadsPauseAll,
        onPressed: () => unawaited(
          ref.read(downloadServiceProvider).setPaused(paused: !paused),
        ),
      ),
      if (hasFailed)
        button(
          key: const ValueKey<String>('downloadsRetryAll'),
          icon: Icons.refresh,
          label: l10n.commonRetry,
          tooltip: l10n.downloadsRetryAllFailed,
          onPressed: () => unawaited(
            ref.read(navisDatabaseProvider).downloadQueueDao.retryAllFailed(),
          ),
        ),
      button(
        key: const ValueKey<String>('downloadsClear'),
        icon: Icons.clear_all,
        label: l10n.downloadsClearShort,
        tooltip: l10n.downloadsClearQueue,
        onPressed: clearQueue,
      ),
    ];
    return Row(
      mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < buttons.length; i++) ...<Widget>[
          if (i > 0 || !expanded) SizedBox(width: i == 0 && !expanded ? 12 : 8),
          buttons[i],
        ],
      ],
    );
  }
}

/// The song's cover (a placeholder while it is unknown) at 48 dp.
class _DownloadCover extends ConsumerWidget {
  const new({required this.song});

  final SongsTableData? song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = this.song;
    return SizedBox(
      width: 48,
      height: 48,
      child: song?.coverArt != null
          ? CoverArtImage(
              coverArtId: song!.coverArt,
              size: 48,
              width: 48,
              height: 48,
              shape: ArtworkShapeRole.cover,
              isExternalSource: song.isExternal,
              remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
            )
          : Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: artworkBorderRadius(
                  ref.watch(coverArtShapeProvider),
                  extent: 48,
                ),
              ),
              child: const Icon(Icons.music_note),
            ),
    );
  }
}

/// Pane width from which Queue rows become a SONG / STATUS table.
const double _kQueueTableMin = kAdaptiveExpandedWidth;

/// Width of the table's STATUS column.
const double _kQueueStatusWidth = 240;

class _QueueTab extends ConsumerWidget {
  const new({
    required this.query,
    required this.onClearQuery,
    required this.gutter,
    required this.bottomBar,
  });

  final String query;
  final VoidCallback onClearQuery;
  final double gutter;

  /// Whether the actions sit in a bar under the list (phones).
  final bool bottomBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final queueAsync = ref.watch(downloadQueueProvider);

    return AsyncBody(
      value: queueAsync,
      data: (items) {
        if (items.isEmpty) {
          return EmptyState(
            title: l10n.downloadsQueueEmpty,
            subtitle: l10n.downloadsQueueEmptySubtitle,
            icon: Icons.download_outlined,
          );
        }

        final filtered = _filterQueue(ref, items, query);
        final paused =
            ref.watch(downloadsPausedProvider).asData?.value ?? false;
        final showBar = bottomBar && filtered.isNotEmpty;
        final dockInset = MediaQuery.paddingOf(context).bottom;

        return LayoutBuilder(
          builder: (context, constraints) {
            final table = constraints.maxWidth >= _kQueueTableMin;
            final list = filtered.isEmpty && query.isNotEmpty
                ? EmptyState(
                    title: l10n.downloadsSearchNoResults(query),
                    icon: Icons.search_off,
                    action: FilledButton.tonalIcon(
                      style: NavisColorStyleData.tonalStyleOf(context),
                      onPressed: onClearQuery,
                      icon: const Icon(Icons.clear_all_outlined),
                      label: Text(l10n.searchShowAll),
                    ),
                  )
                : ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: filtered.length + (table ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (table && index == 0) {
                        return _QueueTableHeader(gutter: gutter);
                      }
                      return _QueueItemTile(
                        item: filtered[index - (table ? 1 : 0)],
                        table: table,
                        gutter: gutter,
                      );
                    },
                  );
            return Column(
              children: <Widget>[
                // At large text on a short phone the card takes at most half
                // the tab and scrolls on its own; the list keeps the rest.
                if (paused)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight / 2,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: StatusCard(
                          key: const ValueKey<String>('downloadsPausedBanner'),
                          glyph: Icon(
                            Icons.pause_circle_outline,
                            size: 24,
                            color: NavisTokens.of(context).quietWarningAccent,
                          ),
                          title: l10n.downloadsPausedBanner,
                          actionLabel: l10n.downloadsResumeAll,
                          actionKey: const ValueKey<String>(
                            'downloadsPausedResume',
                          ),
                          onAction: () => unawaited(
                            ref
                                .read(downloadServiceProvider)
                                .setPaused(paused: false),
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  // The bar takes the dock's slot, so the list stops above it.
                  child: showBar
                      ? MediaQuery.removePadding(
                          context: context,
                          removeBottom: true,
                          child: list,
                        )
                      : list,
                ),
                if (showBar)
                  Padding(
                    key: const ValueKey<String>('downloadsQueueBottomBar'),
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 8 + dockInset),
                    child: _QueueActions(
                      query: query,
                      expanded: true,
                      bar: true,
                    ),
                  ),
              ],
            );
          },
        );
      },
      loading: const ShimmerListPage(count: 8),
      errorTitle: l10n.downloadsErrorLoadingQueue,
      onRetry: () => ref.invalidate(downloadQueueProvider),
    );
  }
}

/// SONG / STATUS column labels of the wide Queue table, aligned with the rows.
class _QueueTableHeader extends StatelessWidget {
  const new({required this.gutter});

  final double gutter;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = Theme.of(context).textTheme.labelMedium;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 4),
      child: Row(
        children: <Widget>[
          // The cover and its gap.
          const SizedBox(width: 48 + 16),
          Expanded(child: Text(l10n.searchTopSong, style: style)),
          SizedBox(
            width: _kQueueStatusWidth,
            child: Text(l10n.downloadsColumnStatus, style: style),
          ),
          // The cancel / retry button.
          const SizedBox(width: 48),
        ],
      ),
    );
  }
}

class _QueueItemTile extends ConsumerWidget {
  const new({required this.item, required this.table, required this.gutter});

  final DownloadQueueTableData item;

  /// Wide pane: the status moves to its own column.
  final bool table;
  final double gutter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final songId = item.songId;
    final songAsync = songId != null
        ? ref.watch(songByIdProvider(songId))
        : null;
    final song = songAsync?.asData?.value;

    final title = song?.title ?? songId ?? '—';
    final artist = song?.artistName ?? '';
    final isActive = item.status == DownloadStatus.downloading;
    final isFailed = item.status == DownloadStatus.failed;
    final playbackState = songId == null
        ? SongPlaybackIndicatorState.inactive
        : ref.watch(songPlaybackIndicatorStateProvider(songId));
    final isSelected = playbackState.isSelected;

    // The row shows plain language only; the technical reason and detail are
    // one long-press (right-click on desktop) away, to paste into a report.
    // Failed rows, and rows held or waiting to retry, record why.
    final hasDetails = item.failureReason != null;
    void copyDetails() => unawaited(_copyErrorDetails(context, item));

    // "64%" while it transfers, "Queued" while it waits; a transfer without
    // a known length shows only the indeterminate bar.
    final status = isFailed
        ? null
        : isActive
        ? (item.progress > 0 ? '${(item.progress * 100).round()}%' : null)
        : l10n.commonQueued;
    final failure = isFailed
        ? '${l10n.downloadsStatusFailed} · '
              '${downloadFailureMessage(l10n, item.failureReason)}'
        : null;
    final bar = isActive
        ? Padding(
            padding: const EdgeInsets.only(top: 4),
            child: LinearProgressIndicator(
              value: item.progress > 0 ? item.progress : null,
              backgroundColor: Theme.of(context)
                  .colorScheme
                  .surfaceContainerHighest,
            ),
          )
        : null;
    final failureText = failure == null
        ? null
        : Text(
            failure,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: colors.error),
          );

    final artistLine = artist.isNotEmpty || (song?.isExternal ?? false)
        ? RemoteSourceMetadataLine(
            metadata: Text(
              table || status == null
                  ? artist
                  : artist.isEmpty
                  ? status
                  : '$artist · $status',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            isRemote: song?.isExternal ?? false,
            spacing: artist.isEmpty ? 0 : 6,
          )
        : (!table && status != null ? Text(status) : null);
    final cancel = IconButton(
      icon: Icon(isFailed ? Icons.refresh : Icons.close),
      tooltip: isFailed
          ? l10n.downloadsRetryFailed
          : l10n.downloadsCancelAction,
      onPressed: () {
        if (isFailed) {
          final dao = ref.read(navisDatabaseProvider).downloadQueueDao;
          unawaited(dao.retry(item.id));
        } else {
          // Stops the transfer too when this item is downloading.
          unawaited(ref.read(downloadServiceProvider).cancelQueueItem(item.id));
        }
      },
    );
    final tileColor = isFailed
        ? colors.error.withValues(alpha: 0.08)
        : isSelected
        ? colors.primary.withValues(alpha: 0.08)
        : null;
    final songTitle = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: isSelected ? TextStyle(color: colors.primary) : null,
    );
    final cover = ArtworkPlaybackMarker(
      state: playbackState,
      child: _DownloadCover(song: song),
    );
    // Wide: a table row whose height follows its status column.
    final tile = table
        ? Material(
            color: tileColor ?? Colors.transparent,
            // The row is its own node: the text cells read as one and the
            // cancel / retry button stays separate, so activating the row
            // never cancels. Long-press copies the details when there are
            // any; there is no tap, so the row is no focus stop.
            child: Semantics(
              container: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: withLongPressHaptic(
                  hasDetails ? copyDetails : null,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 64),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: gutter,
                      vertical: 8,
                    ),
                    child: Row(
                      children: <Widget>[
                        cover,
                        const SizedBox(width: 16),
                        Expanded(
                          child: MergeSemantics(
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      DefaultTextStyle.merge(
                                        style: theme.textTheme.bodyLarge,
                                        child: songTitle,
                                      ),
                                      if (artistLine != null)
                                        DefaultTextStyle.merge(
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                          child: artistLine,
                                        ),
                                    ],
                                  ),
                                ),
                                SizedBox(
                                  width: _kQueueStatusWidth,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      if (status != null) Text(status),
                                      ?bar,
                                      ?failureText,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        cancel,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
        : ListTile(
            enableFeedback: false,
            onLongPress: withLongPressHaptic(hasDetails ? copyDetails : null),
            selected: isSelected,
            selectedColor: colors.primary,
            tileColor: tileColor,
            // Selected rows ignore tileColor, so the playing row's tint and a
            // failed row's error tint both go here.
            selectedTileColor: tileColor,
            leading: cover,
            title: songTitle,
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ?artistLine,
                ?bar,
                if (failureText != null)
                  Semantics(
                    label:
                        '${l10n.downloadsStatusFailed}: '
                        '${downloadFailureMessage(l10n, item.failureReason)}',
                    excludeSemantics: true,
                    child: failureText,
                  ),
              ],
            ),
            trailing: cancel,
          );
    final interactiveTile = hasDetails && isDesktopRuntime
        ? GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTap: copyDetails,
            child: tile,
          )
        : tile;
    return SongPlaybackSemantics(state: playbackState, child: interactiveTile);
  }

  /// Copies "<reason>: <detail>" of a failed download and confirms it.
  static Future<void> _copyErrorDetails(
    BuildContext context,
    DownloadQueueTableData item,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final reason =
        item.failureReason?.name ?? DownloadFailureReason.unknown.name;
    // Rows stored by an earlier version may still quote the server's URI.
    final stored = item.failureDetail;
    final detail = stored == null ? null : redactServerHost(stored);
    await Clipboard.setData(
      ClipboardData(text: detail == null ? reason : '$reason: $detail'),
    );
    if (!context.mounted) return;
    showAppNotice(
      context,
      message: l10n.downloadsErrorDetailsCopied,
      level: AppNoticeLevel.success,
    );
  }
}

// ---------------------------------------------------------------------------
// Downloaded tab — shows permanently cached tracks (uses Riverpod)
// ---------------------------------------------------------------------------

/// Widths of the wide Downloaded table's Format and Size columns, and of the
/// trash and ⋯ buttons after them.
const double _kFormatColumn = 72;
const double _kSizeColumn = 88;
const double _kRowButtons = 96;
const double _kDownloadedActionExtent =
    _kFormatColumn + _kSizeColumn + _kRowButtons;

class _DownloadedTab extends ConsumerWidget {
  const new({
    required this.query,
    required this.onClearQuery,
    required this.gutter,
  });

  final String query;
  final VoidCallback onClearQuery;
  final double gutter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final tracksAsync = ref.watch(permanentCachedTracksProvider);

    return AsyncBody(
      value: tracksAsync,
      data: (tracks) {
        if (tracks.isEmpty) {
          return EmptyState(
            title: l10n.downloadsDownloadedEmpty,
            subtitle: l10n.downloadsDownloadedEmptySubtitle,
            icon: Icons.download_done_outlined,
          );
        }

        // Resolve song data so we can filter by title/artist.
        final resolvedSongs =
            ref.watch(downloadRelatedSongsProvider).asData?.value ??
            const <String, SongsTableData>{};

        final filtered = query.isEmpty
            ? tracks
            : tracks
                  .where((track) {
                    final song = resolvedSongs[track.songId];
                    return searchTextMatches(normalizeSearchText(query), [
                      song?.title ?? track.songId,
                      song?.artistName,
                    ]);
                  })
                  .toList(growable: false);

        // Rows keep their own 12 inset inside the page margin.
        final insets = MediaQuery.paddingOf(context);
        final inset = EdgeInsets.fromLTRB(
          gutter - 12,
          insets.top,
          gutter - 12,
          insets.bottom,
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            // The Format and Size columns need the table row modes.
            final columns =
                ContentLayout.trackMode(
                  constraints.maxWidth - 2 * gutter,
                  MediaQuery.textScalerOf(context),
                ) !=
                TrackRowMode.compact;
            return Column(
              children: <Widget>[
                if (filtered.isEmpty && query.isNotEmpty)
                  Expanded(
                    child: EmptyState(
                      title: l10n.downloadsSearchNoResults(query),
                      icon: Icons.search_off,
                      action: FilledButton.tonalIcon(
                        style: NavisColorStyleData.tonalStyleOf(context),
                        onPressed: onClearQuery,
                        icon: const Icon(Icons.clear_all_outlined),
                        label: Text(l10n.searchShowAll),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.builder(
                      padding: inset,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: filtered.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return columns
                              ? const _DownloadedTableHeader()
                              : const AdaptiveTrackHeader(actionExtent: 48);
                        }
                        final track = filtered[index - 1];
                        return _DownloadedTrackTile(
                          track: track,
                          allTracks: filtered,
                          trackIndex: index - 1,
                          columns: columns,
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        );
      },
      loading: const ShimmerListPage(count: 8, songRows: true, songBadge: true),
      errorTitle: l10n.downloadsErrorLoadingQueue,
      onRetry: () => ref.invalidate(permanentCachedTracksProvider),
    );
  }
}

/// The Downloaded table's labels: [AdaptiveTrackHeader] with the Format and
/// Size labels laid over the action area the rows fill with those values.
class _DownloadedTableHeader extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = Theme.of(context).textTheme.labelMedium;
    return Stack(
      children: <Widget>[
        const AdaptiveTrackHeader(
          actionExtent: _kDownloadedActionExtent,
          showAlbumColumn: false,
        ),
        // The header's 12 inset, then the trash and ⋯ buttons, from the end.
        Positioned.directional(
          textDirection: Directionality.of(context),
          end: 12 + _kRowButtons,
          top: 8,
          width: _kFormatColumn + _kSizeColumn,
          child: Row(
            children: <Widget>[
              SizedBox(
                width: _kFormatColumn,
                child: Text(l10n.downloadsColumnFormat, style: style),
              ),
              SizedBox(
                width: _kSizeColumn,
                child: Text(l10n.mediaInfoSize, style: style),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DownloadedTrackTile extends ConsumerWidget {
  const new({
    required this.track,
    required this.allTracks,
    required this.trackIndex,
    required this.columns,
  });

  final CachedTracksTableData track;
  final List<CachedTracksTableData> allTracks;
  final int trackIndex;

  /// Wide: Format and Size are columns before the buttons; narrow: one badge
  /// line under the title.
  final bool columns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final songAsync = ref.watch(songByIdProvider(track.songId));
    final song = songAsync.asData?.value;

    final title = song?.title ?? track.songId;
    final artist = song?.artistName ?? '';
    final playbackState = ref.watch(
      songPlaybackIndicatorStateProvider(track.songId),
    );
    final isSelected = playbackState.isSelected;

    final deleteButton = IconButton(
      icon: const Icon(Icons.delete_outline),
      tooltip: l10n.downloadsRemoveAction,
      onPressed: () => _confirmAndDelete(context, ref, track, l10n),
    );
    final tile = Builder(
      builder: (rowContext) => AdaptiveTrackRow(
        title: title,
        artist: artist,
        album: song?.albumName,
        duration: song?.duration,
        selected: isSelected,
        isRemote: song?.isExternal ?? false,
        actionExtent: columns ? _kDownloadedActionExtent : 48,
        showAlbumColumn: !columns,
        leading: ArtworkPlaybackMarker(
          state: playbackState,
          child: _DownloadCover(song: song),
        ),
        badge: columns
            ? null
            : Text(
                '${track.format.toUpperCase()} · ${formatBytes(track.fileSize)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
        actions: columns
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
                    width: _kFormatColumn,
                    child: Text(
                      track.format.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  SizedBox(
                    width: _kSizeColumn,
                    child: Text(
                      formatBytes(track.fileSize),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  deleteButton,
                  Builder(
                    builder: (buttonContext) => IconButton(
                      key: ValueKey<String>(
                        'downloadsTrackMenu-${track.songId}',
                      ),
                      icon: const Icon(Icons.more_horiz_rounded),
                      tooltip: l10n.actionMore,
                      onPressed: () {
                        final box =
                            buttonContext.findRenderObject() as RenderBox?;
                        unawaited(
                          _showTrackMenu(
                            context,
                            ref,
                            track,
                            l10n,
                            anchor: secondaryClickMenusEnabled(context)
                                ? box?.localToGlobal(
                                    box.size.center(Offset.zero),
                                  )
                                : null,
                            anchorContext: buttonContext,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              )
            : deleteButton,
        onTap: () => _playTrack(ref),
        onLongPress: () => _showTrackMenu(
          context,
          ref,
          track,
          l10n,
          anchorContext: rowContext,
        ),
      ),
    );
    final interactiveTile = !secondaryClickMenusEnabled(context)
        ? tile
        : GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTapDown: (details) => unawaited(
              _showTrackMenu(
                context,
                ref,
                track,
                l10n,
                anchor: details.globalPosition,
              ),
            ),
            child: tile,
          );
    return SongPlaybackSemantics(state: playbackState, child: interactiveTile);
  }

  Future<void> _confirmAndDelete(
    BuildContext context,
    WidgetRef ref,
    CachedTracksTableData track,
    AppLocalizations l10n,
  ) async {
    final confirmed = await confirmRemoveDownload(context);
    if (!confirmed) return;
    await ref.read(downloadServiceProvider).removeDownloadedTrack(track.songId);
  }

  Future<void> _showTrackMenu(
    BuildContext context,
    WidgetRef ref,
    CachedTracksTableData track,
    AppLocalizations l10n, {
    Offset? anchor,
    BuildContext? anchorContext,
  }) async {
    if (anchor != null && secondaryClickMenusEnabled(context)) {
      final action = await showDesktopContextMenu<_DownloadedTrackAction>(
        context: context,
        anchor: anchor,
        items: <PopupMenuEntry<_DownloadedTrackAction>>[
          PopupMenuItem<_DownloadedTrackAction>(
            value: _DownloadedTrackAction.playNow,
            child: Text(l10n.librarySongMenuPlayNow),
          ),
          PopupMenuItem<_DownloadedTrackAction>(
            value: _DownloadedTrackAction.changeQuality,
            child: Text(l10n.downloadsChangeQuality),
          ),
          PopupMenuItem<_DownloadedTrackAction>(
            value: _DownloadedTrackAction.addQueue,
            child: Text(l10n.librarySongMenuAddToQueue),
          ),
          PopupMenuItem<_DownloadedTrackAction>(
            value: _DownloadedTrackAction.addToPlaylist,
            child: Text(l10n.librarySongMenuAddToPlaylist),
          ),
          // iOS cannot open a folder in Files from the app.
          if (!Platform.isIOS)
            PopupMenuItem<_DownloadedTrackAction>(
              value: _DownloadedTrackAction.openFolder,
              child: Text(l10n.downloadsOpenFolderAction),
            ),
          const PopupMenuDivider(),
          PopupMenuItem<_DownloadedTrackAction>(
            value: _DownloadedTrackAction.removeDownload,
            textStyle: TextStyle(color: Theme.of(context).colorScheme.error),
            child: Text(l10n.downloadsRemoveAction),
          ),
        ],
      );
      if (!context.mounted || action == null) {
        return;
      }
      await _handleTrackMenuAction(context, ref, track, l10n, action);
      return;
    }

    await showNavisModalSheet<void>(
      context: context,
      anchorContext: anchorContext,
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Consumer(
                  builder: (_, headerRef, _) {
                    final song = headerRef
                        .watch(songByIdProvider(track.songId))
                        .asData
                        ?.value;
                    return SongSheetHeader(
                      title: song?.title ?? track.songId,
                      artist: song?.artistName,
                      album: song?.albumName,
                      coverArtId: song?.coverArt,
                      coverArtRevision: song?.coverArtRevision ?? 0,
                      isExternal: song?.isExternal ?? false,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.play_arrow_outlined),
                  title: Text(l10n.librarySongMenuPlayNow),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await _handleTrackMenuAction(
                      context,
                      ref,
                      track,
                      l10n,
                      _DownloadedTrackAction.playNow,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.swap_vert),
                  title: Text(l10n.downloadsChangeQuality),
                  subtitle: Text(
                    l10n.downloadsChangeQualityCurrent(
                      downloadQualityLabel(
                        l10n,
                        downloadedQualityChoice(
                          track,
                          ref
                              .read(songByIdProvider(track.songId))
                              .asData
                              ?.value,
                        ),
                      ),
                    ),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await _handleTrackMenuAction(
                      context,
                      ref,
                      track,
                      l10n,
                      _DownloadedTrackAction.changeQuality,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.queue_music),
                  title: Text(l10n.librarySongMenuAddToQueue),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await _handleTrackMenuAction(
                      context,
                      ref,
                      track,
                      l10n,
                      _DownloadedTrackAction.addQueue,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.playlist_add),
                  title: Text(l10n.librarySongMenuAddToPlaylist),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await _handleTrackMenuAction(
                      context,
                      ref,
                      track,
                      l10n,
                      _DownloadedTrackAction.addToPlaylist,
                    );
                  },
                ),
                // iOS cannot open a folder in Files from the app.
                if (!Platform.isIOS)
                  ListTile(
                    leading: const Icon(Icons.folder_open_outlined),
                    title: Text(l10n.downloadsOpenFolderAction),
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      await _handleTrackMenuAction(
                        context,
                        ref,
                        track,
                        l10n,
                        _DownloadedTrackAction.openFolder,
                      );
                    },
                  ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    l10n.downloadsRemoveAction,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await _handleTrackMenuAction(
                      context,
                      ref,
                      track,
                      l10n,
                      _DownloadedTrackAction.removeDownload,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Plays this download, with the whole downloads list when Album Queue is on.
  void _playTrack(WidgetRef ref) => playSongIdInCollection(
    ref,
    allTracks.map((t) => t.songId).toList(growable: false),
    trackIndex,
    expandMatchFlows: true,
  );

  Future<void> _handleTrackMenuAction(
    BuildContext context,
    WidgetRef ref,
    CachedTracksTableData track,
    AppLocalizations l10n,
    _DownloadedTrackAction action,
  ) async {
    switch (action) {
      case _DownloadedTrackAction.playNow:
        _playTrack(ref);
        return;
      case _DownloadedTrackAction.changeQuality:
        final currentChoice = downloadedQualityChoice(
          track,
          ref.read(songByIdProvider(track.songId)).asData?.value,
        );
        final preference = await ref
            .read(navisDatabaseProvider)
            .appSettingsDao
            .getDownloadQualityPreference();
        if (!context.mounted) return;
        // An explicit change always asks, whatever the saved preference.
        final choice = await showDownloadQualitySheet(
          context,
          initialChoice: currentChoice,
          format: currentChoice.format ?? preference.format,
        );
        if (choice == null) return;
        final service = ref.read(downloadServiceProvider);
        await service.removeDownloadedTrack(track.songId);
        await service.enqueueSong(
          track.songId,
          forceRedownload: true,
          quality: choice.quality,
          format: choice.format,
        );
        if (context.mounted) {
          showAppNotice(
            context,
            message: l10n.downloadsRedownloadQueued,
            level: AppNoticeLevel.success,
          );
        }
        return;
      case _DownloadedTrackAction.addQueue:
        final song = ref.read(songByIdProvider(track.songId)).asData?.value;
        await ref.read(queueProvider.notifier).add(track.songId);
        if (context.mounted) {
          showAppNotice(
            context,
            message: l10n.librarySongAddedToQueue(song?.title ?? track.songId),
            level: AppNoticeLevel.success,
          );
        }
        return;
      case _DownloadedTrackAction.addToPlaylist:
        await showAddToPlaylistSheet(context, ref, <String>[track.songId]);
        return;
      case _DownloadedTrackAction.openFolder:
        final opened = await openDirectoryInFileManager(
          File(track.filePath).parent.path,
        );
        if (!opened && context.mounted) {
          showAppNotice(
            context,
            message: l10n.downloadsOpenFolderError,
            level: AppNoticeLevel.error,
          );
        }
        return;
      case _DownloadedTrackAction.removeDownload:
        await _confirmAndDelete(context, ref, track, l10n);
        return;
    }
  }
}

/// iOS keeps permanent downloads in the app's Documents folder, which the
/// Files app shows. There is no folder to choose (no security-scoped
/// bookmarks), so the settings show a note instead of the custom-folder
/// controls.
final downloadsInFilesAppProvider = Provider<bool>((ref) => Platform.isIOS);

enum _DownloadedTrackAction {
  playNow,
  changeQuality,
  addQueue,
  addToPlaylist,
  openFolder,
  removeDownload,
}

// ---------------------------------------------------------------------------
// Download Settings tab
// ---------------------------------------------------------------------------

class _DownloadSettingsTab extends ConsumerStatefulWidget {
  const new({required this.gutter});

  final double gutter;

  @override
  ConsumerState<_DownloadSettingsTab> createState() =>
      _DownloadSettingsTabState();
}

class _DownloadSettingsTabState extends ConsumerState<_DownloadSettingsTab> {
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
      // A permanent download of a compatible quality is skipped, as the
      // download service skips it.
      candidates = liked
          .where((song) {
            final track = cached[song.id];
            return track == null ||
                track.cacheType != CacheType.permanent ||
                !isCacheQualityCompatible(
                  track,
                  quality,
                  saved?.format,
                  song: song,
                );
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
    final confirm = await showConfirmDialog(
      context,
      title: l10n.cacheSettingsClearPermanent,
      message: l10n.cacheSettingsClearPermanentConfirm,
      confirmLabel: l10n.cacheSettingsClearPermanent,
      destructive: true,
    );
    if (!confirm || !mounted) return;

    setState(() => _clearing = true);
    try {
      final tracks = await ref
          .read(navisDatabaseProvider)
          .cacheDao
          .watchCachedTracksByType(CacheType.permanent)
          .first;
      await ref
          .read(downloadServiceProvider)
          .removeDownloadedTracks(tracks.map((t) => t.songId));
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
    final permanentStats = ref.watch(permanentCacheStatsProvider);
    final inFilesApp = ref.watch(downloadsInFilesAppProvider);
    final customFolderEnabled =
        !inFilesApp && ref.watch(customDownloadFolderEnabledProvider);
    final customFolderPath = ref.watch(customDownloadFolderPathProvider);
    final manualMatching = ref.watch(manualDownloadMatchingProvider);
    final updatingFolder = ref
        .watch(customDownloadFolderControllerProvider)
        .busy;

    if (_clearing || updatingFolder) {
      return Center(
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
    }

    final settings = <Widget>[
      const _DownloadQualitySettings(),
      const _ConcurrentDownloadsTile(),
      if (!isDesktopRuntime)
        NavisSwitchListTile(
          title: Text(l10n.cacheSettingsWifiOnlyDownloads),
          subtitle: Text(l10n.cacheSettingsWifiOnlyDownloadsSub),
          value: ref.watch(wifiOnlyDownloadsProvider),
          onChanged: _updateWifiOnlyDownloads,
        ),
      NavisSwitchListTile(
        key: const ValueKey<String>('downloadsAutoDownloadLikedSwitch'),
        title: Text(l10n.cacheSettingsAutoDownloadStarred),
        subtitle: Text(l10n.cacheSettingsAutoDownloadStarredSub),
        value: ref.watch(autoDownloadStarredOnWifiProvider),
        onChanged: _updateAutoDownloadLiked,
      ),
      if (inFilesApp)
        ListTile(
          key: const ValueKey<String>('downloadsFilesAppTile'),
          leading: const Icon(Icons.folder_outlined),
          title: Text(l10n.downloadsFilesAppTitle),
          subtitle: Text(l10n.downloadsFilesAppSubtitle),
        )
      else
        NavisSwitchListTile(
          key: const ValueKey<String>('downloadsCustomFolderSwitch'),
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
              ? (enabled) => _toggleCustomDownloadFolder(context, ref, enabled)
              : null,
        ),
      if (_supportsCustomDownloadFolderSelection && customFolderEnabled)
        ListTile(
          leading: const Icon(Icons.folder_open_outlined),
          title: Text(l10n.downloadsCustomFolderChooseAction),
          subtitle: _CustomFolderLabel(path: customFolderPath),
          onTap: () => _pickCustomDownloadFolder(context, ref),
        ),
      if (_supportsCustomDownloadFolderSelection && customFolderEnabled)
        ListTile(
          leading: const Icon(Icons.manage_search_outlined),
          title: Text(l10n.downloadsRescanTitle),
          subtitle: Text(l10n.downloadsRescanSubtitle),
          onTap: _rescanCustomDownloadFolder,
        ),
      if (_supportsCustomDownloadFolderSelection && customFolderEnabled)
        ListTile(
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
    ];
    final theme = Theme.of(context);
    // The storage figure: big, with the song count under it.
    final storage = permanentStats.when(
      data: (stats) => Card.filled(
        key: const ValueKey<String>('downloadsStorageCard'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      formatBytes(stats.totalBytes),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.cacheSettingsPermanentTrackCount(stats.trackCount),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.download_done_outlined,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const SizedBox.shrink(),
    );
    final clearAll = ListTile(
      leading: Icon(Icons.delete_outline, color: theme.colorScheme.error),
      title: Text(
        l10n.cacheSettingsClearPermanent,
        style: TextStyle(color: theme.colorScheme.error),
      ),
      onTap: _clearDownloads,
    );
    final gutter = widget.gutter;
    const section = SizedBox(height: 24);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Wide: the storage, missing downloads and Clear All beside the
        // settings group card.
        if (constraints.maxWidth >= 1000) {
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      storage,
                      section,
                      const DownloadMissingSection(),
                      section,
                      clearAll,
                    ],
                  ),
                ),
                SizedBox(width: gutter),
                Expanded(
                  flex: 3,
                  child: Card.filled(
                    key: const ValueKey<String>('downloadsSettingsCard'),
                    margin: EdgeInsets.zero,
                    child: Column(children: settings),
                  ),
                ),
              ],
            ),
          );
        }
        return ListView(
          padding: EdgeInsets.only(bottom: gutter),
          children: <Widget>[
            ...settings,
            section,
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter - 8),
              child: storage,
            ),
            section,
            const DownloadMissingSection(),
            section,
            clearAll,
          ],
        );
      },
    );
  }
}

/// The saved download quality and the transcode format.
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            l10n.downloadsSettingsQualitySection,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey<String>('downloadQualityMode:$selected'),
            isExpanded: true,
            initialValue: selected,
            decoration: InputDecoration(
              labelText: l10n.downloadsSettingsQualityLabel,
            ),
            items: <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(
                value: _ask,
                child: Text(l10n.downloadsSettingsQualityAsk),
              ),
              DropdownMenuItem<String>(
                value: _original,
                child: Text(l10n.downloadQualityOriginal),
              ),
              for (final kbps in kDownloadBitRateOptions)
                DropdownMenuItem<String>(
                  value: '$kbps',
                  child: Text(
                    downloadQualityLabel(
                      l10n,
                      DownloadQualityChoice(
                        quality: '$kbps',
                        format: preference.format,
                      ),
                    ),
                  ),
                ),
            ],
            onChanged: (value) {
              if (value == null || value == selected) return;
              unawaited(switch (value) {
                _ask => dao.updateDownloadQuality(
                  mode: DownloadQualityMode.ask,
                ),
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
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey<String>('downloadFormat:${preference.format}'),
            isExpanded: true,
            initialValue: preference.format,
            decoration: InputDecoration(
              labelText: l10n.downloadsSettingsFormatLabel,
              helperText: l10n.downloadsSettingsFormatHelper,
            ),
            items: <DropdownMenuItem<String>>[
              for (final format in kDownloadFormatOptions)
                DropdownMenuItem<String>(
                  value: format,
                  child: Text(downloadFormatLabel(format)),
                ),
            ],
            onChanged: preference.mode == DownloadQualityMode.original
                ? null
                : (value) {
                    if (value == null || value == preference.format) return;
                    unawaited(dao.updateDownloadFormat(value));
                  },
          ),
        ],
      ),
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
