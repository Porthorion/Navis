import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/database/daos/library_dao.dart' show GenreSummary;
import 'package:navis/src/database/navis_database.dart' show PlaylistsTableData;
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/features/player/presentation/radio_playback.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/search/presentation/play_search_song.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart'
    show SettingsPageWidth;
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/search/presentation/search_song_menu.dart';
import 'package:navis/src/features/search/presentation/search_top_results.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

/// Below this body height (a short window with the keyboard up) the filter
/// chips and the offline banner give way to the results: the search bar and
/// padding take about 150 px, and the results need a little more.
const double _kSearchFiltersMinHeight = 200;

/// Field, chips, banner and lists on tablet and desktop share this measure.
const double _kSearchMeasure = 1200;

/// Content width from which the results use three columns.
const double _kSearchColumnsMinWidth = 1000;

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  // Shared by the results and recent-search lists; only one is shown.
  final _listScrollController = ScrollController();
  // Filter chips navigate to the relevant section; no inline expansion tracking needed.
  late final ProviderSubscription<int> _focusRequestSubscription;
  late final ProviderSubscription<bool> _playerExpandedSubscription;
  int _lastFocusRequest = 0;
  bool _isPlayerExpanded = false;
  // The last state that had results, kept on screen while the next query loads.
  SearchResultsState? _lastShown;

  @override
  void initState() {
    super.initState();

    final initial = ref.read(searchQueryProvider);
    if (initial.isNotEmpty) {
      _controller.text = initial;
    }

    _lastFocusRequest = ref.read(searchFocusRequestProvider);
    _isPlayerExpanded = ref.read(playerSheetExpandedProvider);
    _focusNode.canRequestFocus = !_isPlayerExpanded;

    _focusRequestSubscription = ref.listenManual<int>(
      searchFocusRequestProvider,
      (previous, next) {
        if (next == _lastFocusRequest) {
          return;
        }
        _lastFocusRequest = next;
        // Re-selecting Search returns its list to the top and focuses the
        // field, ready for a new query.
        if (_listScrollController.hasClients) {
          unawaited(
            _listScrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            ),
          );
        }
        _requestSearchFocus(selectAllIfHasText: true);
      },
    );

    _playerExpandedSubscription = ref.listenManual<bool>(
      playerSheetExpandedProvider,
      (previous, next) {
        _isPlayerExpanded = next;
        _focusNode.canRequestFocus = !next;
        if (next) {
          _dismissSearchFocus();
        }
      },
    );
  }

  @override
  void dispose() {
    _focusRequestSubscription.close();
    _playerExpandedSubscription.close();
    _controller.dispose();
    _focusNode.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    ref.read(searchQueryProvider.notifier).submit(value);
  }

  void _onSearchSubmitted(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final dao = ref.read(navisDatabaseProvider).historyDao;
    unawaited(dao.saveSearchQuery(trimmed));
  }

  void _applyRecentSearch(String query) {
    // Reusing a recent search makes it the newest again.
    unawaited(
      ref.read(navisDatabaseProvider).historyDao.saveSearchQuery(query),
    );
    _controller.text = query;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    ref.read(searchQueryProvider.notifier).submit(query);
    _dismissSearchFocus();
  }

  void _clearSearch() {
    _controller.clear();
    ref.read(searchQueryProvider.notifier).clear();
    _requestSearchFocus();
  }

  void _dismissSearchFocus() {
    if (!mounted) {
      return;
    }
    NavService.dismissKeyboard(context);
    if (_focusNode.hasFocus) {
      _focusNode.unfocus();
    }
  }

  void _requestSearchFocus({bool selectAllIfHasText = false}) {
    if (!mounted || _isPlayerExpanded || !_focusNode.canRequestFocus) {
      return;
    }

    if (selectAllIfHasText && _focusNode.hasFocus) {
      _scheduleSelectAllSearchTextIfPresent();
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isPlayerExpanded || !_focusNode.canRequestFocus) {
        return;
      }
      _focusNode.requestFocus();
      if (selectAllIfHasText) {
        _scheduleSelectAllSearchTextIfPresent();
      }
    });
  }

  void _scheduleSelectAllSearchTextIfPresent() {
    if (!mounted) {
      return;
    }
    // EditableText may collapse selection as focus is acquired, so apply
    // select-all after focus settles.
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) {
          return;
        }
        _selectAllSearchTextIfPresent();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _selectAllSearchTextIfPresent();
        });
      }),
    );
  }

  void _selectAllSearchTextIfPresent() {
    if (!mounted || !_focusNode.hasFocus) {
      return;
    }
    final text = _controller.text;
    if (text.isEmpty) {
      return;
    }
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: text.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final query = ref.watch(searchQueryProvider);
    final hasQuery = query.trim().isNotEmpty;
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final desktopMode = adaptiveContext.useDesktopShell;
    final layoutClass = adaptiveContext.desktopLayoutClass;
    final adaptiveLayoutClass = adaptiveContext.adaptiveLayoutClass;
    final compactWideLandscapeMode = adaptiveContext.useCompactWideLandscape;
    final compactHorizontalInset = compactWideLandscapeMode ? 10.0 : 12.0;
    final tabletMode =
        !desktopMode && adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;

    // Sync the text controller when the query changes externally
    // (e.g. NavService.openSearch sets the provider from radio tap).
    if (_controller.text != query) {
      _controller.text = query;
      _controller.selection = TextSelection.fromPosition(
        TextPosition(offset: query.length),
      );
    }
    // A cleared field ends the search session: the next query starts with the
    // shimmer instead of the old results.
    if (!hasQuery) _lastShown = null;

    if (desktopMode) {
      return Scaffold(
        body: SafeArea(
          child: DesktopFrame(
            layoutClass: layoutClass,
            padding: EdgeInsets.zero,
            child: _buildWideBody(
              hasQuery: hasQuery,
              horizontal: 24,
              showTitle: DesktopNavigationPresentationScope.iconsOnlyOf(
                context,
              ),
            ),
          ),
        ),
      );
    }

    if (tabletMode && !compactWideLandscapeMode) {
      return Scaffold(
        body: SafeArea(
          // The floating dock's slot is bottom padding the lists keep (S2d).
          bottom: false,
          child: _buildWideBody(hasQuery: hasQuery, horizontal: 24),
        ),
      );
    }

    if (tabletMode) {
      // Compact wide landscape (a phone on its side): the field stays on top
      // and everything shares the full width.
      return Scaffold(
        body: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compactHorizontalInset,
              12,
              compactHorizontalInset,
              16,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showFilters =
                    constraints.maxHeight >= _kSearchFiltersMinHeight;
                return Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(child: _buildField(hasQuery)),
                        const OfflineGlyph(),
                      ],
                    ),
                    if (showFilters) const SizedBox(height: 10),
                    if (hasQuery && showFilters) ...<Widget>[
                      const _SearchFilterChips(),
                      const _OfflineSearchBanner(),
                    ],
                    Expanded(
                      child: hasQuery
                          ? _buildResults()
                          : _buildRecentSearches(),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    }

    if (compactWideLandscapeMode) {
      return Scaffold(
        appBar: AppBar(
          title: _buildField(hasQuery),
          actions: const <Widget>[OfflineGlyph()],
        ),
        body: Column(
          children: <Widget>[
            if (hasQuery) const _SearchFilterChips(),
            if (hasQuery) const _OfflineSearchBanner(),
            Expanded(
              child: hasQuery ? _buildResults() : _buildRecentSearches(),
            ),
          ],
        ),
      );
    }

    return _buildPhone(l10n, hasQuery);
  }

  Widget _buildField(
    bool hasQuery, {
    bool desktopMode = false,
    bool inDock = false,
  }) => _SearchBar(
    controller: _controller,
    focusNode: _focusNode,
    hint: AppLocalizations.of(context)!.searchHint,
    onChanged: _onQueryChanged,
    onSubmitted: _onSearchSubmitted,
    onClear: hasQuery ? _clearSearch : null,
    desktopMode: desktopMode,
    inDock: inDock,
  );

  /// Tablet and desktop: title, field, chips, banner and the list share one
  /// centred 1200 measure, field left-aligned with the title line.
  Widget _buildWideBody({
    required bool hasQuery,
    required double horizontal,
    bool showTitle = false,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return SettingsPageWidth(
      maxWidth: _kSearchMeasure,
      child: LayoutBuilder(
        key: const ValueKey<String>('searchMeasure'),
        builder: (context, constraints) {
          final showFilters = constraints.maxHeight >= _kSearchFiltersMinHeight;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (showTitle)
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
                  child: Text(
                    l10n.navSearch,
                    key: const ValueKey<String>('desktopSearchWorkspaceTitle'),
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 10),
                // The desktop workspace has the sidebar glyph; touch tablets
                // keep the 40 dp reserve beside the field.
                child: showTitle
                    ? _buildField(hasQuery, desktopMode: true)
                    : Row(
                        children: <Widget>[
                          Expanded(
                            child: _buildField(hasQuery, desktopMode: true),
                          ),
                          const OfflineGlyph(),
                        ],
                      ),
              ),
              if (hasQuery && showFilters)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal - 20),
                  child: const _SearchFilterChips(desktopMode: true),
                ),
              if (hasQuery && showFilters)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  child: const _OfflineSearchBanner(desktopMode: true),
                ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal - 16),
                  child: hasQuery
                      ? _buildResults(desktopMode: true, allowColumns: true)
                      : _buildRecentSearches(desktopMode: true),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Phone: large title top left; the field and chips sit at the bottom in
  /// thumb reach, riding on the keyboard, with recents and results above.
  Widget _buildPhone(AppLocalizations l10n, bool hasQuery) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.maxHeight;
            final showChips = hasQuery && height >= _kSearchFiltersMinHeight;
            final showTitle = height >= _kSearchFiltersMinHeight * 2;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (showTitle)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: OfflineGlyphTitle(
                      child: Text(
                        l10n.navSearch,
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                if (hasQuery && showChips) const _OfflineSearchBanner(),
                Expanded(
                  // The dock slot is below the field, not under the list.
                  // The halo of the card fades its end, so the list clears it;
                  // the flat Docked block has no halo.
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      padding: MediaQuery.paddingOf(context).copyWith(
                        bottom: (DockFrame.maybeOf(context)?.docked ?? false)
                            ? 0
                            : kDockHaloReach,
                      ),
                    ),
                    child: hasQuery
                        ? _buildResults()
                        : _buildRecentSearches(bottomUp: true),
                  ),
                ),
                // Up: Flex paints in child order, so the card and its halo
                // paint first and the chips above it stay unfaded.
                Column(
                  mainAxisSize: MainAxisSize.min,
                  verticalDirection: VerticalDirection.up,
                  children: <Widget>[
                    DockFieldCard(field: _buildField(hasQuery, inDock: true)),
                    if (showChips) const _SearchFilterChips(),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Whether [state] has anything to list under the current filter.
  bool _hasResults(
    SearchResultsState state,
    SearchCollectionMatches collections,
    SearchResultType? filter,
  ) {
    final data = state.result;
    return state.genres.isNotEmpty ||
        data.artists.isNotEmpty ||
        data.albums.isNotEmpty ||
        data.songs.isNotEmpty ||
        (collections.playlists.isNotEmpty &&
            (filter == null || filter == SearchResultType.playlists)) ||
        (collections.stations.isNotEmpty &&
            (filter == null || filter == SearchResultType.radio));
  }

  Widget _buildResults({bool desktopMode = false, bool allowColumns = false}) {
    final results = ref.watch(debouncedSearchProvider);
    final query = ref.watch(searchQueryProvider).trim();
    final filter = ref.watch(searchFilterProvider);
    final collections = ref.watch(searchCollectionMatchesProvider);
    final l10n = AppLocalizations.of(context)!;

    if (results.hasError && !results.isLoading) {
      _lastShown = null;
      return ErrorState(
        title: l10n.searchLoadError,
        onRetry: () => ref.invalidate(debouncedSearchProvider),
      );
    }

    // `value` keeps the previous query's results while a new one loads, so
    // typing never blanks the page. A pass with nothing yet (the local half
    // of a new query came back empty while the server is asked) keeps the
    // last results too; shimmer only when the session has none.
    var state = results.value;
    final loading = results.isLoading || (state?.isWaitingForApi ?? false);
    if (state != null && _hasResults(state, collections, filter)) {
      _lastShown = state;
    } else if (state == null || loading) {
      state = _lastShown;
    } else {
      // A settled empty pass ends the session's old results.
      _lastShown = null;
    }
    if (state == null) {
      return const ShimmerListPage(count: 8);
    }
    final hasResults = _hasResults(state, collections, filter);
    if (!hasResults && state.remoteSearchFailed) {
      return ErrorState(
        title: l10n.searchLoadError,
        onRetry: () => ref.invalidate(debouncedSearchProvider),
      );
    }
    if (!hasResults) {
      return EmptyState(
        title: l10n.searchNoResultsForQuery(query),
        subtitle: l10n.searchNoResultsSubtitle,
        icon: Icons.search_off,
      );
    }

    final data = state.result;
    // When a category filter is active, auto-expand that section.
    bool isExpanded(SearchResultType type) => filter == type;
    void toggle(SearchResultType type) => ref
        .read(searchFilterProvider.notifier)
        .select(filter == type ? null : type);

    final top = state.topResults.isEmpty
        ? null
        : SearchTopResultsSection(
            topResults: state.topResults,
            desktopMode: desktopMode,
          );
    final artists = data.artists.isEmpty
        ? null
        : _ArtistResultsSection(
            artists: data.artists,
            desktopMode: desktopMode,
            expanded: isExpanded(SearchResultType.artists),
            onToggleExpanded: () => toggle(SearchResultType.artists),
          );
    final genres = state.genres.isEmpty
        ? null
        : _GenreResultsSection(genres: state.genres, desktopMode: desktopMode);
    final albums = data.albums.isEmpty
        ? null
        : _AlbumResultsSection(
            albums: data.albums,
            desktopMode: desktopMode,
            expanded: isExpanded(SearchResultType.albums),
            onToggleExpanded: () => toggle(SearchResultType.albums),
          );
    final songs = data.songs.isEmpty
        ? null
        : _SongResultsSection(
            songs: data.songs,
            desktopMode: desktopMode,
            expanded: isExpanded(SearchResultType.songs),
            onToggleExpanded: () => toggle(SearchResultType.songs),
          );
    final playlists =
        collections.playlists.isNotEmpty &&
            (filter == null || filter == SearchResultType.playlists)
        ? _PlaylistResultsSection(
            playlists: collections.playlists,
            desktopMode: desktopMode,
            expanded: isExpanded(SearchResultType.playlists),
            onToggleExpanded: () => toggle(SearchResultType.playlists),
          )
        : null;
    final radio =
        collections.stations.isNotEmpty &&
            (filter == null || filter == SearchResultType.radio)
        ? _RadioResultsSection(
            stations: collections.stations,
            desktopMode: desktopMode,
            expanded: isExpanded(SearchResultType.radio),
            onToggleExpanded: () => toggle(SearchResultType.radio),
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // One thin bar in a fixed slot, so the list never jumps.
        SizedBox(
          height: 2,
          child: loading ? const LinearProgressIndicator() : null,
        ),
        Expanded(
          child: DockInsetBuilder(
            builder: (context, dockInset) => LayoutBuilder(
              builder: (context, constraints) {
                // Three columns when the width allows and no section is
                // expanded by a filter / Show All.
                final columns =
                    allowColumns &&
                    filter == null &&
                    constraints.maxWidth >= _kSearchColumnsMinWidth;
                return ListView(
                  controller: _listScrollController,
                  padding:
                      (desktopMode
                              ? const EdgeInsets.fromLTRB(8, 6, 8, 20)
                              : EdgeInsets.zero)
                          .add(EdgeInsets.only(bottom: dockInset)),
                  children: <Widget>[
                    if (columns) ...<Widget>[
                      ?top,
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          for (final (i, group) in <List<Widget?>>[
                            <Widget?>[songs],
                            <Widget?>[albums, playlists],
                            <Widget?>[artists, genres, radio],
                          ].indexed)
                            Expanded(
                              child: Column(
                                key: ValueKey<String>('searchResultColumn-$i'),
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: group.whereType<Widget>().toList(),
                              ),
                            ),
                        ],
                      ),
                    ] else
                      ...<Widget?>[
                        top,
                        // The type heading is gone under a filter: keep the
                        // gap it used to give below Top Results.
                        if (filter != null && top != null)
                          const SizedBox(height: 8),
                        artists,
                        genres,
                        albums,
                        songs,
                        playlists,
                        radio,
                      ].whereType<Widget>(),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecentSearches({
    bool desktopMode = false,
    bool bottomUp = false,
  }) {
    final recentAsync = ref.watch(recentSearchesProvider);
    final l10n = AppLocalizations.of(context)!;

    return recentAsync.when(
      data: (searches) {
        if (searches.isEmpty) {
          return EmptyState(title: l10n.searchHint, icon: Icons.search);
        }
        final dao = ref.read(navisDatabaseProvider).historyDao;
        final header = Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  l10n.searchRecentTitle,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: () => unawaited(dao.clearRecentSearches()),
                child: Text(l10n.searchClearRecent),
              ),
            ],
          ),
        );
        final rows = <Widget>[
          for (final s in searches)
            ListTile(
              key: ValueKey<String>('recentSearch-${s.query}'),
              minTileHeight: desktopMode ? 52 : 64,
              leading: const Icon(Icons.history),
              title: Text(
                s.query,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: l10n.searchRemoveRecent(s.query),
                icon: const Icon(Icons.close),
                onPressed: () => unawaited(dao.removeRecentSearch(s.query)),
              ),
              onTap: () => _applyRecentSearch(s.query),
            ),
        ];
        return DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            controller: _listScrollController,
            // Phone: anchored to the bottom, newest row nearest the field.
            reverse: bottomUp,
            padding:
                (desktopMode
                        ? const EdgeInsets.fromLTRB(8, 8, 8, 8)
                        : EdgeInsets.zero)
                    .add(EdgeInsets.only(bottom: dockInset)),
            children: bottomUp
                ? <Widget>[...rows, header]
                : <Widget>[header, ...rows],
          ),
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const new({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
    this.desktopMode = false,
    this.inDock = false,
    this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final bool desktopMode;

  /// Inside a `DockFieldCard`, which supplies the fill.
  final bool inDock;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final border = OutlineInputBorder(
      borderRadius: desktopMode
          ? NavisShapeData.of(context).mdAll
          : NavisShapeData.of(context).controlAll,
      borderSide: BorderSide.none,
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: false,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search),
        border: border,
        enabledBorder: border,
        focusedBorder: border,
        fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
        filled: !inDock,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: NavisSpace.sm,
          vertical: 14,
        ),
        suffixIcon: onClear != null
            ? IconButton(
                tooltip: l10n.searchClearQuery,
                icon: const Icon(Icons.close),
                onPressed: onClear,
              )
            : null,
      ),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
    );
  }
}

class _SearchFilterChips extends ConsumerWidget {
  const new({this.desktopMode = false});

  final bool desktopMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final selected = ref.watch(searchFilterProvider);
    final collections = ref.watch(searchCollectionMatchesProvider);

    Widget chip(String label, SearchResultType? type) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected == type,
        onSelected: (_) => ref
            .read(searchFilterProvider.notifier)
            .select(selected == type ? null : type),
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: desktopMode ? 20 : 16,
        vertical: 4,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            chip(l10n.searchFilterAll, null),
            chip(l10n.searchArtistsSection, SearchResultType.artists),
            chip(l10n.searchAlbumsSection, SearchResultType.albums),
            chip(l10n.searchSongsSection, SearchResultType.songs),
            // Playlists and radio appear only while the query matches them.
            if (selected == SearchResultType.playlists ||
                collections.playlists.isNotEmpty)
              chip(l10n.searchPlaylistsSection, SearchResultType.playlists),
            if (selected == SearchResultType.radio ||
                collections.stations.isNotEmpty)
              chip(l10n.searchRadioSection, SearchResultType.radio),
          ],
        ),
      ),
    );
  }
}

class _OfflineSearchBanner extends ConsumerWidget {
  const new({this.desktopMode = false});

  final bool desktopMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOffline = ref.watch(searchIsOfflineProvider);
    if (!isOffline) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: desktopMode ? 12 : 16,
        vertical: 8,
      ),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Row(
        children: <Widget>[
          Icon(
            Icons.cloud_off,
            size: 16,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Text(
            l10n.searchLocalOfflineBanner,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistResultsSection extends ConsumerWidget {
  const new({
    required this.artists,
    required this.expanded,
    required this.onToggleExpanded,
    this.desktopMode = false,
  });

  final List<Artist> artists;
  final bool expanded;
  final bool desktopMode;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final artistShape = ref.watch(artistCardShapeProvider);
    final artistRadius = artworkBorderRadius(artistShape, extent: 40);
    final visible = expanded ? artists : artists.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!expanded)
          NavisSectionHeader(
            title: l10n.searchArtistsSection,
            compact: true,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
            onSeeAll: artists.length > 5 ? onToggleExpanded : null,
            seeAllLabel: l10n.searchShowAll,
          ),
        ...visible.map((artist) {
          final isRemote = isExternalCatalogSource(
            id: artist.id,
            apiIsExternal: artist.isExternal,
          );
          final leading = ClipRRect(
            borderRadius: artistRadius,
            child: SizedBox(
              width: 40,
              height: 40,
              child: CoverArtImage(
                coverArtId: artist.coverArt,
                size: 80,
                width: 40,
                height: 40,
                borderRadius: artistRadius,
                placeholderIcon: Icons.person_outline,
                isExternalSource: isRemote,
                remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
              ),
            ),
          );
          if (desktopMode) {
            return DesktopListRow(
              leading: leading,
              title: artist.name,
              subtitleWidget: _SearchResultMetadata(
                text: artist.albumCount != null
                    ? l10n.searchAlbumCount(artist.albumCount!)
                    : '',
                isRemote: isRemote,
              ),
              trailing: Builder(
                builder: (buttonContext) => IconButton(
                  icon: const Icon(Icons.more_horiz),
                  tooltip: MaterialLocalizations.of(buttonContext)
                      .showMenuTooltip,
                  onPressed: () {
                    final renderObject = buttonContext.findRenderObject();
                    if (renderObject is! RenderBox) return;
                    unawaited(
                      showArtistContextMenu(
                        context,
                        ref,
                        artist.id,
                        anchor: renderObject.localToGlobal(
                          renderObject.size.center(Offset.zero),
                        ),
                      ),
                    );
                  },
                ),
              ),
              onTap: () => NavService.openArtistDetail(
                context,
                ref,
                artist.id,
                name: artist.name,
              ),
              onSecondaryTapDown: (details) => unawaited(
                showArtistContextMenu(
                  context,
                  ref,
                  artist.id,
                  anchor: details.globalPosition,
                ),
              ),
            );
          }
          return ListTile(
            leading: leading,
            title: Text(artist.name),
            subtitle: _SearchResultMetadata(
              text: artist.albumCount != null
                  ? l10n.searchAlbumCount(artist.albumCount!)
                  : '',
              isRemote: isRemote,
            ),
            onTap: () => NavService.openArtistDetail(
              context,
              ref,
              artist.id,
              name: artist.name,
            ),
            enableFeedback: false,
            onLongPress: withLongPressHaptic(
              () => unawaited(showArtistContextMenu(context, ref, artist.id)),
            ),
            trailing: Builder(
              builder: (buttonContext) => IconButton(
                icon: const Icon(Icons.more_horiz),
                tooltip: MaterialLocalizations.of(buttonContext)
                    .showMenuTooltip,
                onPressed: () {
                  final renderObject = buttonContext.findRenderObject();
                  if (renderObject is! RenderBox) return;
                  unawaited(
                    showArtistContextMenu(
                      context,
                      ref,
                      artist.id,
                      anchor: renderObject.localToGlobal(
                        renderObject.size.center(Offset.zero),
                      ),
                    ),
                  );
                },
              ),
            ),
          );
        }),
      ],
    );
  }
}

/// A playlist or radio-station result row, styled like the other sections.
Widget _collectionRow({
  required bool desktopMode,
  required Key key,
  required Widget leading,
  required String title,
  required VoidCallback onTap,
  String? subtitle,
  Widget? trailing,
}) => desktopMode
    ? DesktopListRow(
        key: key,
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        onTap: onTap,
      )
    : ListTile(
        key: key,
        leading: leading,
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: trailing,
        onTap: onTap,
      );

/// Genres matching the query, from the local index (so they work offline).
class _GenreResultsSection extends ConsumerWidget {
  const new({required this.genres, this.desktopMode = false});

  final List<GenreSummary> genres;
  final bool desktopMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        NavisSectionHeader(
          title: l10n.searchGenresSection,
          compact: true,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
        ),
        for (final genre in genres)
          _collectionRow(
            desktopMode: desktopMode,
            key: ValueKey<String>('searchGenre-${genre.key}'),
            leading: const SizedBox(
              width: 40,
              height: 40,
              child: Icon(Icons.sell_outlined),
            ),
            title: genre.name,
            subtitle:
                '${l10n.playlistsSongCount(genre.songCount)} • '
                '${l10n.artistCardAlbumCount(genre.albumCount)}',
            onTap: () => NavService.openGenreDetail(context, ref, genre.key),
          ),
      ],
    );
  }
}

class _PlaylistResultsSection extends ConsumerWidget {
  const new({
    required this.playlists,
    required this.expanded,
    required this.onToggleExpanded,
    this.desktopMode = false,
  });

  final List<PlaylistsTableData> playlists;
  final bool expanded;
  final bool desktopMode;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final visible = expanded ? playlists : playlists.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!expanded)
          NavisSectionHeader(
            title: l10n.searchPlaylistsSection,
            compact: true,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
            onSeeAll: playlists.length > 5 ? onToggleExpanded : null,
            seeAllLabel: l10n.searchShowAll,
          ),
        ...visible.map(
          (playlist) => _collectionRow(
            desktopMode: desktopMode,
            key: ValueKey<String>('searchPlaylist-${playlist.id}'),
            leading: SizedBox(
              width: 40,
              height: 40,
              child: CoverArtImage(
                coverArtId: playlist.coverArt,
                size: 80,
                width: 40,
                height: 40,
                shape: ArtworkShapeRole.cover,
                semanticLabel: playlist.name,
              ),
            ),
            title: playlist.name,
            subtitle: playlist.isLocal
                ? l10n.playlistDetailMeta(
                    l10n.playlistsOnDevice,
                    playlist.songCount ?? 0,
                  )
                : playlist.songCount == null
                ? null
                : l10n.playlistsSongCount(playlist.songCount!),
            onTap: () =>
                NavService.openPlaylistDetail(context, ref, playlist.id),
          ),
        ),
      ],
    );
  }
}

class _RadioResultsSection extends ConsumerWidget {
  const new({
    required this.stations,
    required this.expanded,
    required this.onToggleExpanded,
    this.desktopMode = false,
  });

  final List<InternetRadioStation> stations;
  final bool expanded;
  final bool desktopMode;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final activeStationId = ref.watch(currentRadioStationIdProvider);
    final visible = expanded ? stations : stations.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!expanded)
          NavisSectionHeader(
            title: l10n.searchRadioSection,
            compact: true,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
            onSeeAll: stations.length > 5 ? onToggleExpanded : null,
            seeAllLabel: l10n.searchShowAll,
          ),
        ...visible.map((station) {
          final playing = activeStationId == station.id;
          void toggle() =>
              toggleRadioStation(context, ref, station, isPlaying: playing);
          final host = Uri.tryParse(station.streamUrl)?.host ?? '';
          return _collectionRow(
            desktopMode: desktopMode,
            key: ValueKey<String>('searchRadioStation-${station.id}'),
            leading: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                playing ? Icons.radio : Icons.radio_outlined,
                color: playing ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
            title: station.name,
            subtitle: playing ? l10n.nowPlayingTitle : host,
            trailing: IconButton(
              tooltip: playing ? l10n.radioStopStation : l10n.nowPlayingPlay,
              onPressed: toggle,
              icon: Icon(
                playing ? Icons.stop_circle_outlined : Icons.play_arrow_rounded,
              ),
            ),
            onTap: toggle,
          );
        }),
      ],
    );
  }
}

class _AlbumResultsSection extends ConsumerWidget {
  const new({
    required this.albums,
    required this.expanded,
    required this.onToggleExpanded,
    this.desktopMode = false,
  });

  final List<Album> albums;
  final bool expanded;
  final bool desktopMode;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final coverShape = ref.watch(coverArtShapeProvider);
    final coverRadius = artworkBorderRadius(coverShape, extent: 48);
    final visible = expanded ? albums : albums.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!expanded)
          NavisSectionHeader(
            title: l10n.searchAlbumsSection,
            compact: true,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
            onSeeAll: albums.length > 5 ? onToggleExpanded : null,
            seeAllLabel: l10n.searchShowAll,
          ),
        ...visible.map((album) {
          final isRemote = isExternalCatalogSource(
            id: album.id,
            apiIsExternal: album.isExternal,
          );
          final leading = CoverArtImage(
            coverArtId: album.coverArt,
            size: 80,
            width: 48,
            height: 48,
            borderRadius: coverRadius,
            isExternalSource: isRemote,
            remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
          );
          if (desktopMode) {
            return DesktopListRow(
              leading: leading,
              title: album.name,
              subtitleWidget: _SearchResultMetadata(
                text: album.artist ?? '',
                isRemote: isRemote,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => NavService.openAlbumDetail(
                context,
                ref,
                album.id,
                name: album.name,
                artistName: album.artist,
              ),
            );
          }
          return ListTile(
            leading: leading,
            title: Text(album.name),
            subtitle: _SearchResultMetadata(
              text: album.artist ?? '',
              isRemote: isRemote,
            ),
            onTap: () => NavService.openAlbumDetail(
              context,
              ref,
              album.id,
              name: album.name,
              artistName: album.artist,
            ),
          );
        }),
      ],
    );
  }
}

class _SongResultsSection extends ConsumerWidget {
  const new({
    required this.songs,
    required this.expanded,
    required this.onToggleExpanded,
    this.desktopMode = false,
  });

  final List<Song> songs;
  final bool expanded;
  final bool desktopMode;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final coverShape = ref.watch(coverArtShapeProvider);
    final coverRadius = artworkBorderRadius(coverShape, extent: 48);
    final visible = expanded ? songs : songs.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!expanded)
          NavisSectionHeader(
            title: l10n.searchSongsSection,
            compact: true,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
            onSeeAll: songs.length > 5 ? onToggleExpanded : null,
            seeAllLabel: l10n.searchShowAll,
          ),
        if (expanded && visible.isNotEmpty)
          AdaptiveTrackHeader(actionExtent: desktopMode ? null : 48),
        ...visible.asMap().entries.map((entry) {
          final song = entry.value;
          final playbackState = ref.watch(
            songPlaybackIndicatorStateProvider(song.id),
          );
          final isSelected = playbackState.isSelected;
          final isRemote = isExternalCatalogSource(
            id: song.id,
            apiIsExternal: song.isExternal,
          );
          final tile = Builder(
            builder: (rowContext) => AdaptiveTrackRow(
              title: song.title,
              artist: songArtistLine(song.artists, song.artist),
              album: song.album,
              duration: song.duration,
              selected: isSelected,
              isRemote: isRemote,
              actionExtent: desktopMode ? null : 48,
              downloadStatus: desktopMode
                  ? null
                  : SongDownloadStatusGlyph(songId: song.id),
              leading: ArtworkPlaybackMarker(
                state: playbackState,
                child: CoverArtImage(
                  coverArtId: song.coverArt,
                  size: 80,
                  width: 48,
                  height: 48,
                  borderRadius: coverRadius,
                  isExternalSource: isRemote,
                  remoteSourceIndicatorPolicy:
                      RemoteSourceIndicatorPolicy.hidden,
                ),
              ),
              actions: desktopMode
                  ? DesktopSongActions.forSongId(
                      songId: song.id,
                      isExternal: isRemote,
                      keyPrefix: 'search-song',
                      onMore: (anchor, anchorContext) => showSearchSongMenu(
                        context,
                        ref,
                        song,
                        anchor: anchor,
                        anchorContext: anchorContext,
                      ),
                    )
                  : null,
              onTap: () => unawaited(playSearchSong(ref.container, song)),
              onLongPress: () => showSearchSongMenu(
                context,
                ref,
                song,
                anchorContext: rowContext,
              ),
              onSecondaryTapDown: (details) => showSearchSongMenu(
                context,
                ref,
                song,
                anchor: details.globalPosition,
              ),
            ),
          );
          return SongPlaybackSemantics(state: playbackState, child: tile);
        }),
      ],
    );
  }
}

class _SearchResultMetadata extends StatelessWidget {
  const new({required this.text, required this.isRemote});

  final String text;
  final bool isRemote;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return RemoteSourceMetadataLine(
      metadata: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
      isRemote: isRemote,
      spacing: text.isEmpty ? 0 : 8,
    );
  }
}
