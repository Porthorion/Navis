import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_refresh_indicator.dart';
import 'package:navis/src/features/library/presentation/radio_station_dialogs.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_section_count_provider.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/player/presentation/radio_playback.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';

/// The Library Radio section.
class RadioTabContent extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.scrollController,
    this.typeFilterQuery = '',
    this.onClearTypeFilter,
  });

  /// Optional external [ScrollController] so that a parent widget (e.g.
  /// `LibraryScreen`) can programmatically scroll this tab to the top.
  final ScrollController? scrollController;

  /// The Library type-to-filter query (desktop): only stations whose name
  /// contains it (case-insensitive) are shown. Touch layouts filter with
  /// their own search field instead.
  final String typeFilterQuery;

  /// Clears the enclosing Library type-to-filter query. Standalone Radio has
  /// no type filter and leaves this unset; the search field still clears.
  final VoidCallback? onClearTypeFilter;

  @override
  ConsumerState<RadioTabContent> createState() => _RadioTabContentState();
}

class _RadioTabContentState extends ConsumerState<RadioTabContent> {
  final TextEditingController _filterController = TextEditingController();

  /// The active filter: the typed Library query on desktop, else the field.
  String get _query =>
      (widget.typeFilterQuery.isNotEmpty
              ? widget.typeFilterQuery
              : _filterController.text)
          .trim();

  @override
  void initState() {
    super.initState();
    // Pick up server-side edits on every open. The first open is already
    // fetching, and the previous list stays visible while this reloads.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !ref.read(radioStationsProvider).isLoading) {
        ref.invalidate(radioStationsProvider);
      }
    });
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  void _clearFilter() {
    _filterController.clear();
    widget.onClearTypeFilter?.call();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final stationsAsync = ref.watch(radioStationsProvider);
    final local =
        ref.watch(localRadioStationsProvider).value ??
        const <InternetRadioStation>[];
    final isAdmin = ref.watch(serverUserIsAdminProvider).asData?.value ?? false;

    final typeFilterQuery = _query;
    List<InternetRadioStation> filtered(List<InternetRadioStation> list) {
      if (typeFilterQuery.isEmpty) return list;
      final query = normalizeSearchText(typeFilterQuery);
      return list
          .where((station) => searchTextMatches(query, [station.name]))
          .toList();
    }

    Widget sections(List<InternetRadioStation>? server, {Object? error}) {
      final visibleLocal = filtered(local);
      final visibleServer = filtered(server ?? const <InternetRadioStation>[]);
      final headed = local.isNotEmpty;
      if (visibleLocal.isEmpty && visibleServer.isEmpty && error == null) {
        if (server == null && local.isEmpty) {
          return const ShimmerListPage(count: 8);
        }
        final isFilteredEmpty =
            typeFilterQuery.isNotEmpty &&
            (headed || (server?.isNotEmpty ?? false));
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: <Widget>[
            EmptyState(
              title: isFilteredEmpty
                  ? l10n.radioFilteredEmptyTitle(typeFilterQuery)
                  : l10n.radioEmptyTitle,
              subtitle: isFilteredEmpty
                  ? l10n.radioFilteredEmptySubtitle
                  : l10n.radioEmptySubtitle,
              icon: isFilteredEmpty
                  ? Icons.search_off_outlined
                  : Icons.radio_outlined,
              action: isFilteredEmpty
                  ? FilledButton.tonalIcon(
                      style: NavisColorStyleData.tonalStyleOf(context),
                      key: const ValueKey<String>('radioClearTypeFilterAction'),
                      onPressed: _clearFilter,
                      icon: const Icon(Icons.filter_alt_off_outlined),
                      label: Text(l10n.radioFilteredEmptyAction),
                    )
                  : FilledButton.tonalIcon(
                      style: NavisColorStyleData.tonalStyleOf(context),
                      key: const ValueKey<String>('radioEmptyAddAction'),
                      onPressed: () => showRadioStationEditor(context, ref),
                      icon: const Icon(Icons.add),
                      label: Text(l10n.radioAddStation),
                    ),
            ),
          ],
        );
      }
      return DockInsetBuilder(
        builder: (context, dockInset) => CustomScrollView(
          controller: widget.scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (visibleLocal.isNotEmpty)
              _stationSection(
                context,
                ref,
                visibleLocal,
                title: l10n.radioSectionDevice,
                isLocal: true,
                isAdmin: isAdmin,
              ),
            if (error != null)
              SliverToBoxAdapter(
                child: ErrorState(
                  key: const ValueKey<String>('radio-server-load-error'),
                  title: l10n.radioLoadErrorTitle,
                  message: radioErrorMessage(l10n, error),
                  onRetry: () => ref.invalidate(radioStationsProvider),
                  retryLabel: l10n.commonRetry,
                ),
              ),
            if (visibleServer.isNotEmpty)
              _stationSection(
                context,
                ref,
                visibleServer,
                title: headed ? l10n.radioSectionServer : null,
                isLocal: false,
                isAdmin: isAdmin,
              ),
            // Keeps the last row clear of the add button.
            const SliverToBoxAdapter(child: SizedBox(height: 72)),
            SliverToBoxAdapter(child: SizedBox(height: dockInset)),
          ],
        ),
      );
    }

    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final showFilterField =
        !desktopMode &&
        (local.isNotEmpty || (stationsAsync.value?.isNotEmpty ?? false));
    // The empty state carries its own Add Station button then.
    final emptyStateAdds =
        local.isEmpty && (stationsAsync.value?.isEmpty ?? false);
    // A hidden field must not keep filtering stations that appear later.
    if (!desktopMode && !showFilterField && _filterController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _filterController.clear();
        setState(() {});
      });
    }

    final content = Stack(
      children: [
        Positioned.fill(
          child: NavisRefreshIndicator(
            onRefresh: () async {
              ref.invalidate(radioStationsProvider);
              try {
                await ref.read(radioStationsProvider.future);
              } on Object {
                // RefreshIndicator should remain usable even if server radio
                // endpoints are unavailable.
              }
            },
            child: stationsAsync.when(
              data: sections,
              // A reload keeps the last server stations (`.value`).
              loading: () => local.isEmpty && stationsAsync.value == null
                  ? const ShimmerListPage(count: 8)
                  : sections(stationsAsync.value),
              // A failed reload keeps the last server stations, silently.
              error: (error, _) => stationsAsync.hasValue
                  ? sections(stationsAsync.value)
                  : local.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: <Widget>[
                        ErrorState(
                          title: l10n.radioLoadErrorTitle,
                          message: radioErrorMessage(l10n, error),
                          onRetry: () => ref.invalidate(radioStationsProvider),
                          retryLabel: l10n.commonRetry,
                        ),
                      ],
                    )
                  : sections(stationsAsync.value, error: error),
            ),
          ),
        ),
      ],
    );
    if (desktopMode) {
      return LibraryDesktopPage(
        title: librarySectionLabel(l10n, LibrarySection.radio),
        count: libraryCountLabel(
          l10n.libraryCountStations,
          ref.watch(librarySectionCountProvider(LibrarySection.radio)),
        ),
        controller: _filterController,
        hint: l10n.radioFilterHint,
        typedQuery: widget.typeFilterQuery,
        onChanged: (_) => setState(() {}),
        onClear: _clearFilter,
        onClearTyped: () => widget.onClearTypeFilter?.call(),
        actions: <Widget>[
          if (!emptyStateAdds)
            FilledButton.icon(
              key: const ValueKey<String>('radioAddFab'),
              onPressed: () => showRadioStationEditor(context, ref),
              icon: const Icon(Icons.add),
              label: Text(l10n.radioAddStation),
            ),
        ],
        child: content,
      );
    }
    return Column(
      children: [
        LibraryToolbar(
          count: libraryCountLabel(
            l10n.libraryCountStations,
            ref.watch(librarySectionCountProvider(LibrarySection.radio)),
          ),
          controller: showFilterField ? _filterController : null,
          hint: l10n.radioFilterHint,
          onChanged: (_) => setState(() {}),
          onClear: _clearFilter,
          actions: <Widget>[
            if (!emptyStateAdds)
              IconButton(
                key: const ValueKey<String>('radioAddFab'),
                tooltip: l10n.radioAddStation,
                color: Theme.of(context).colorScheme.primary,
                icon: const Icon(Icons.add),
                onPressed: () => showRadioStationEditor(context, ref),
              ),
          ],
        ),
        Expanded(child: content),
      ],
    );
  }

  /// One grid of stations, with an optional section [title] above it.
  /// Device stations are always editable; server stations only for admins.
  Widget _stationSection(
    BuildContext context,
    WidgetRef ref,
    List<InternetRadioStation> stations, {
    required String? title,
    required bool isLocal,
    required bool isAdmin,
  }) {
    final activeStationId = ref.watch(currentRadioStationIdProvider);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final padding = ContentLayout.padding(constraints.crossAxisExtent);
        final width = (constraints.crossAxisExtent - padding * 2).clamp(
          0.0,
          double.infinity,
        );
        if (width <= 0) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }
        final geometry = ContentLayout.radio(width);
        // Reserve two scaled name lines and one host line in every card.
        final painter = TextPainter(
          text: TextSpan(
            text: 'Ag\nAg',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final nameHeight = painter.height;
        painter.text = TextSpan(
          text: 'Ag',
          style: Theme.of(context).textTheme.bodySmall,
        );
        painter.layout();
        final height = (nameHeight + painter.height + 32).clamp(
          96.0,
          double.infinity,
        );
        painter.dispose();
        final grid = SliverPadding(
          padding: EdgeInsets.all(padding)
              .copyWith(top: title == null ? padding : 8, bottom: padding),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: geometry.columns,
              mainAxisExtent: height,
              crossAxisSpacing: geometry.gap,
              mainAxisSpacing: geometry.gap,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final station = stations[index];
              final playing = activeStationId == station.id;
              return _RadioStationCard(
                station: station,
                playing: playing,
                onTap: () => toggleRadioStation(
                  context,
                  ref,
                  station,
                  isPlaying: playing,
                ),
                onActions: isLocal || isAdmin
                    ? (anchor) => _showStationActions(
                        context,
                        ref,
                        station,
                        isLocal: isLocal,
                        anchor: anchor,
                      )
                    : null,
              );
            }, childCount: stations.length),
          ),
        );
        if (title == null) return grid;
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  start: padding,
                  end: padding,
                  top: padding,
                ),
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            grid,
          ],
        );
      },
    );
  }

  Future<void> _showStationActions(
    BuildContext context,
    WidgetRef ref,
    InternetRadioStation station, {
    required bool isLocal,
    Offset? anchor,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final _StationAction? action;
    if (anchor != null && secondaryClickMenusEnabled(context)) {
      action = await showDesktopContextMenu<_StationAction>(
        context: context,
        anchor: anchor,
        items: <PopupMenuEntry<_StationAction>>[
          PopupMenuItem<_StationAction>(
            value: _StationAction.edit,
            child: Text(l10n.radioEditStation),
          ),
          const PopupMenuDivider(),
          PopupMenuItem<_StationAction>(
            value: _StationAction.delete,
            textStyle: TextStyle(color: colors.error),
            child: Text(l10n.radioDeleteStation),
          ),
        ],
      );
    } else {
      action = await showNavisModalSheet<_StationAction>(
        context: context,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(l10n.radioEditStation),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_StationAction.edit),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: colors.error),
                title: Text(
                  l10n.radioDeleteStation,
                  style: TextStyle(color: colors.error),
                ),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_StationAction.delete),
              ),
            ],
          ),
        ),
      );
    }
    if (!context.mounted || action == null) return;
    switch (action) {
      case _StationAction.edit:
        await showRadioStationEditor(
          context,
          ref,
          existing: station,
          isLocal: isLocal,
        );
      case _StationAction.delete:
        await showRadioStationDelete(context, ref, station, isLocal: isLocal);
    }
  }
}

enum _StationAction { edit, delete }

class _RadioStationCard extends StatelessWidget {
  const new({
    required this.station,
    required this.playing,
    required this.onTap,
    this.onActions,
  });
  final InternetRadioStation station;
  final bool playing;
  final VoidCallback onTap;

  /// Opens Edit/Delete at the given global position; null when the user may
  /// not change this station.
  final void Function(Offset? anchor)? onActions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final host = Uri.tryParse(station.streamUrl)?.host ?? '';
    final action = playing ? l10n.radioStopStation : l10n.nowPlayingPlay;
    return Semantics(
      selected: playing,
      child: Card(
        key: ValueKey('radioStation-${station.id}'),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          enableFeedback: false,
          onLongPress: withLongPressHaptic(
            onActions == null
                ? null
                : () {
                    final box = context.findRenderObject()! as RenderBox;
                    // Long-press is touch: only desktop anchors a popup to it.
                    onActions!(
                      isDesktopRuntime
                          ? box.localToGlobal(box.size.center(Offset.zero))
                          : null,
                    );
                  },
          ),
          onSecondaryTapDown: onActions == null
              ? null
              : (details) => onActions!(details.globalPosition),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 8),
            child: Row(
              children: [
                Icon(
                  playing ? Icons.radio : Icons.radio_outlined,
                  color: playing ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        station.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: playing ? colors.primary : colors.onSurface,
                        ),
                      ),
                      if (playing || host.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          playing ? l10n.nowPlayingTitle : host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: IconButton(
                    tooltip: action,
                    onPressed: onTap,
                    icon: Icon(
                      playing
                          ? Icons.stop_circle_outlined
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
