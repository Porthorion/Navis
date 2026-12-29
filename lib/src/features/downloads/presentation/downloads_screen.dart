import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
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
import 'package:navis/src/common_widgets/dock_inset.dart';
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
    show DownloadService;
import 'package:navis/src/features/downloads/domain/download_failure_message.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/downloads/data/download_directory_picker.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/offline_glyph.dart';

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
  final _pageScroll = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey _fieldKey = GlobalKey();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabController.dispose();
    _pageScroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  void _revealFocus(bool hasFocus) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (!hasFocus || focused == null) return;
    Scrollable.ensureVisible(
      focused,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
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
    final searchHint = tab == 0
        ? l10n.downloadsQueueSearchHint
        : l10n.downloadsSearchHint;
    final tabLabels = <String>[
      l10n.downloadsTabQueue,
      l10n.downloadsTabDownloaded,
    ];
    final tabs = <Widget>[for (final label in tabLabels) Tab(text: label)];
    final problem = ref.watch(downloadFolderProblemProvider).asData?.value;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = desktopMode || constraints.maxWidth >= _kDownloadsWideMin;
        final gutter = _downloadsGutter(constraints.maxWidth);
        // Portrait phone: the field sits in the bottom dock card, like
        // Settings and Search; landscape has no room with the keyboard up.
        final inDock =
            !wide && MediaQuery.orientationOf(context) == Orientation.portrait;
        final field = ListFilterField(
          fieldKey: _fieldKey,
          pill: true,
          controller: _searchController,
          hint: searchHint,
          onChanged: (value) => setState(() => _query = value),
          onClear: _clearSearch,
          inDock: inDock,
        );
        final tabViews = TabBarView(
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
          ],
        );
        return Scaffold(
          appBar: desktopMode
              ? null
              : AppBar(
                  actions: const <Widget>[OfflineGlyph()],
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
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, body) {
                      final card = problem == null
                          ? null
                          : Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: wide ? gutter - 16 : 0,
                              ),
                              child: DownloadFolderHoldBanner(problem: problem),
                            );
                      // While the hold card shows, the tabs keep this much
                      // and the whole page scrolls when that does not fit.
                      // The 48 leaves some header to drag it back by.
                      final minTabs = card == null
                          ? 0.0
                          : math.max(
                              0.0,
                              math.min(body.maxHeight - 48, 280 * textScale),
                            );
                      // What is below the fold of a held page shows by a
                      // scrollbar that stays.
                      return Scrollbar(
                        controller: _pageScroll,
                        thumbVisibility: card != null,
                        child: CustomScrollView(
                          controller: _pageScroll,
                          primary: false,
                          scrollBehavior: ScrollConfiguration.of(context)
                              .copyWith(scrollbars: false),
                          slivers: <Widget>[
                            SliverToBoxAdapter(
                              // Tab traversal only ever scrolls onwards, so a
                              // wrap back to the header would land off screen.
                              child: Focus(
                                canRequestFocus: false,
                                skipTraversal: true,
                                onFocusChange: _revealFocus,
                                child: Column(
                                  children: <Widget>[
                                    // Above the header on touch, so it shows
                                    // without scrolling in landscape.
                                    if (!desktopMode && card != null) card,
                                    if (wide)
                                      _DownloadsDesktopCommandStrip(
                                        controller: _tabController,
                                        tabs: tabs,
                                        gutter: gutter,
                                        showTitle: desktopMode,
                                        searchController: _searchController,
                                        searchHint: searchHint,
                                        query: _query,
                                        onSearchChanged: (value) =>
                                            setState(() => _query = value),
                                        onClearSearch: _clearSearch,
                                      )
                                    else if (!inDock)
                                      field,
                                    if (desktopMode && card != null) card,
                                  ],
                                ),
                              ),
                            ),
                            SliverLayoutBuilder(
                              // Stable key + one MediaQuery wrapper: `inDock` flipping on
                              // rotate/resize must not remount the tab views (it reset
                              // the Downloaded scroll offset).
                              key: const ValueKey<String>('downloadsTabViews'),
                              builder: (_, sliver) => SliverToBoxAdapter(
                                child: SizedBox(
                                  height: math.max(
                                    minTabs,
                                    body.maxHeight -
                                        sliver.precedingScrollExtent,
                                  ),
                                  // In the dock the card takes the shell's slot: the lists
                                  // clear its halo (the flat Docked block has none) instead.
                                  // The Builder reads the Scaffold body's MediaQuery (AppBar
                                  // inset and keyboard already consumed), not the window's.
                                  child: Builder(
                                    builder: (bodyContext) => MediaQuery(
                                      data: inDock
                                          ? MediaQuery.of(bodyContext).copyWith(
                                              padding:
                                                  MediaQuery.paddingOf(
                                                    bodyContext,
                                                  ).copyWith(
                                                    bottom:
                                                        (DockFrame.maybeOf(
                                                              bodyContext,
                                                            )?.docked ??
                                                            false)
                                                        ? 0
                                                        : kDockHaloReach,
                                                  ),
                                            )
                                          : MediaQuery.of(bodyContext),
                                      child: tabViews,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                // Pinned above the keyboard (the Scaffold shrinks the body).
                if (inDock) DockFieldCard(field: field),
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
                IconButton(
                  key: const ValueKey<String>('desktopDownloadsBackButton'),
                  icon: const Icon(Icons.arrow_back),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => NavService.back(
                    context,
                    fallback: SettingsPage.downloads.location,
                  ),
                ),
                const SizedBox(width: 4),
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
          Padding(
            padding: const EdgeInsets.only(top: 12),
            // The field flexes and the last button ends on the
            // measure edge; where they do not fit (large text, a
            // narrow pane) the buttons go under the field.
            child: LayoutBuilder(
              builder: (context, constraints) {
                final stacked = constraints.maxWidth < 600 * scale;
                if (controller.index != 0) return search;
                final actions = _QueueActions(query: query, expanded: stacked);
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
        ],
      ),
    );
  }
}

Future<void> toggleCustomDownloadFolder(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  if (enabled) {
    await pickCustomDownloadFolder(context, ref);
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

Future<void> pickCustomDownloadFolder(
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
      message: switch (error) {
        DownloadFolderUnavailableException(:final problem) =>
          downloadFolderProblemMessage(l10n, problem),
        FileSystemException(:final message) => l10n.downloadsCustomFolderError(
          message,
        ),
        _ => l10n.downloadsScanError,
      },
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
  DownloadFolderProblem.serverRefused => l10n.downloadsHoldServerRefused,
};

/// Try Again and Retry: the user's repair of a held download folder. Without a
/// hold it only checks the folder and starts the queue.
void _repairHeldFolder(WidgetRef ref) =>
    unawaited(ref.read(downloadServiceProvider).refreshDownloadFolder());

class DownloadFolderHoldBanner extends ConsumerWidget {
  const new({required this.problem});
  final DownloadFolderProblem problem;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final busy = ref.watch(customDownloadFolderControllerProvider).busy;
    // Another folder does not help against a server that refuses.
    final serverRefused = problem == DownloadFolderProblem.serverRefused;
    // No start padding, so the first label lines up with the title.
    final firstStyle = TextButton.styleFrom(
      padding: const EdgeInsetsDirectional.fromSTEB(0, 8, 12, 8),
    );
    // The extra 4 dp on each side brings StatusCard's 12 dp inset to the
    // 16 dp edge of the search field and the list.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: StatusCard(
        key: const ValueKey<String>('downloadsFolderHoldBanner'),
        glyph: Icon(
          serverRefused ? Icons.cloud_off_outlined : Icons.folder_off_outlined,
          size: 24,
          color: NavisTokens.of(context).quietWarningAccent,
        ),
        title: downloadFolderProblemMessage(l10n, problem),
        footer: Wrap(
          spacing: 8,
          children: [
            // With no folder set there is nothing to try.
            if (problem != DownloadFolderProblem.unset)
              TextButton(
                style: firstStyle,
                onPressed: busy ? null : () => _repairHeldFolder(ref),
                child: Text(l10n.downloadsFolderHoldTryAgain),
              ),
            if (!serverRefused) ...[
              TextButton(
                style: problem == DownloadFolderProblem.unset
                    ? firstStyle
                    : null,
                onPressed: busy
                    ? null
                    : () => pickCustomDownloadFolder(context, ref),
                child: Text(l10n.downloadsFolderHoldChoose),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => toggleCustomDownloadFolder(context, ref, false),
                child: Text(l10n.downloadsFolderHoldUseAppStorage),
              ),
            ],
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
          ...songArtistSearchFields(song?.artists, song?.artistName),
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
          onPressed: () {
            final dao = ref.read(navisDatabaseProvider).downloadQueueDao;
            unawaited(dao.retryAllFailed());
            _repairHeldFolder(ref);
          },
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
                      return DownloadQueueItemTile(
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

/// One queue row (cover, progress, cancel or retry); shared with the Library
/// Downloaded page, which uses the narrow list row.
class DownloadQueueItemTile extends ConsumerWidget {
  const new({required this.item, this.table = false, this.gutter = 0});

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
    final artist = songArtistLine(song?.artists, song?.artistName) ?? '';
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
    // A finished file that cannot be read waits in the queue.
    final isParked =
        item.status == DownloadStatus.queued &&
        hasDetails &&
        DownloadService.hasFinishedJournal(item);
    final failure = isFailed
        ? '${l10n.downloadsStatusFailed} · '
              '${downloadFailureMessage(l10n, item.failureReason)}'
        : isParked
        ? downloadFailureMessage(l10n, item.failureReason)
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
          _repairHeldFolder(ref);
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
                if (failureText != null && !isFailed) failureText,
                if (failureText != null && isFailed)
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
                      ...songArtistSearchFields(
                        song?.artists,
                        song?.artistName,
                      ),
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

    final notOnServer = song?.serverDeletedAt != null;
    final title = song?.title ?? track.songId;
    final artist = songArtistLine(song?.artists, song?.artistName) ?? '';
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
        // Wide rows have no badge line, so the note rides on the artist.
        artist: notOnServer && columns
            ? [
                artist,
                l10n.downloadsNotOnServerBadge,
              ].where((part) => part.isNotEmpty).join(' · ')
            : artist,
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
                '${notOnServer ? '${l10n.downloadsNotOnServerBadge} · ' : ''}'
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
    await confirmAndRemoveDownloads(context, ref, <String>[track.songId]);
  }

  Future<void> _showTrackMenu(
    BuildContext context,
    WidgetRef ref,
    CachedTracksTableData track,
    AppLocalizations l10n, {
    Offset? anchor,
    BuildContext? anchorContext,
  }) async {
    // Change quality deletes the file and then cannot re-download a song the
    // server no longer has, so it is not offered for those.
    final canChangeQuality =
        ref
            .read(songByIdProvider(track.songId))
            .asData
            ?.value
            ?.serverDeletedAt ==
        null;
    if (anchor != null && secondaryClickMenusEnabled(context)) {
      final action = await showDesktopContextMenu<_DownloadedTrackAction>(
        context: context,
        anchor: anchor,
        items: <PopupMenuEntry<_DownloadedTrackAction>>[
          PopupMenuItem<_DownloadedTrackAction>(
            value: _DownloadedTrackAction.playNow,
            child: Text(l10n.librarySongMenuPlayNow),
          ),
          if (canChangeQuality)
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
                if (canChangeQuality)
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
        var own = const <String, String>{};
        // The same quality replaces nothing, but still drops a waiting change.
        if (!choice.sameQualityAs(currentChoice)) {
          own = await service.ownDownloads([track.songId]);
          if (!context.mounted) return;
          if (own.isNotEmpty &&
              !await showConfirmDialog(
                context,
                title: l10n.downloadsReplaceOwnTitle,
                message: l10n.downloadsReplaceOwnMessage,
                confirmLabel: l10n.downloadsReplaceOwnAction,
                destructive: true,
              )) {
            return;
          }
        }
        final queued = await service.changeDownloadQuality(
          track.songId,
          from: currentChoice,
          to: choice,
          confirmed: own,
        );
        if (queued == null && context.mounted) {
          showAppNotice(
            context,
            message: l10n.downloadsChangedMeanwhile,
            level: AppNoticeLevel.error,
          );
        }
        if (queued == true && context.mounted) {
          showAppNotice(
            context,
            category: AppNoticeCategory.downloadQueued,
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
            category: AppNoticeCategory.addedToQueue,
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

enum _DownloadedTrackAction {
  playNow,
  changeQuality,
  addQueue,
  addToPlaylist,
  openFolder,
  removeDownload,
}
