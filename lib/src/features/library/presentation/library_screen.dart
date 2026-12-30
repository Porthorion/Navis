import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_menu_picker.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_refresh_indicator.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/common_widgets/album_download_badge.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/features/library/presentation/library_list_rows.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/common_widgets/type_to_filter.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/home/presentation/trending_detail_screen.dart';
import 'package:navis/src/features/library/presentation/genre_providers.dart';
import 'package:navis/src/features/library/presentation/library_browse_models.dart';
import 'package:navis/src/features/library/presentation/radio_screen.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_section_count_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/domain/playlist_ownership.dart';
import 'package:navis/src/features/playlists/presentation/create_playlist_dialog.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/features/playlists/presentation/playlist_actions_menu.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/routing/library_section_navigation_scope.dart';
import 'package:navis/src/common_widgets/responsive_content_grid.dart';
import 'package:navis/src/common_widgets/content_shelf.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/features/library/presentation/downloaded_tab.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:navis/src/features/library/presentation/liked_playback_provider.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/tab_labels_fit.dart';
import 'package:navis/src/theme/motion_policy.dart';

part 'library_support_widgets.dart';
part 'library_tabs.dart';
part 'library_genres_tab.dart';
part 'library_page_picker.dart';

enum _AlbumSort { recentlyAdded, newest, name, artist, byYear }

bool _likedSongMatchesTypeFilter(SongsTableData song, String normalizedQuery) =>
    searchTextMatches(normalizedQuery, [
      song.title,
      ...songArtistSearchFields(song.artists, song.artistName),
      song.albumName,
    ]);

List<SongsTableData> _filterLikedSongs(
  List<SongsTableData> songs, {
  Set<String>? downloadedSongIds,
  String typeFilterQuery = '',
}) {
  final downloadFiltered = downloadedSongIds == null
      ? songs
      : songs
            .where((song) => downloadedSongIds.contains(song.id))
            .toList(growable: false);
  if (typeFilterQuery.isEmpty) {
    return downloadFiltered;
  }

  final normalizedQuery = normalizeSearchText(typeFilterQuery);
  return downloadFiltered
      .where((song) => _likedSongMatchesTypeFilter(song, normalizedQuery))
      .toList(growable: false);
}

class LibraryScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

/// A section of the artist grid is the active letter once its header is
/// within this distance of the grid's top: under one grid row, so at most a
/// partial row of the previous section shows above it.
const double _kArtistGridActiveLetterOffset = 48;

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with TickerProviderStateMixin, TypeToFilter<LibraryScreen> {
  _AlbumSort _albumSort = _AlbumSort.recentlyAdded;
  bool _downloadedOnly = false;
  bool _artistsLikedOnly = false;
  bool _albumsLikedOnly = false;
  final ScrollController _albumsScrollController = ScrollController();
  final ScrollController _likedScrollController = ScrollController();
  final ScrollController _downloadedScrollController = ScrollController();
  final TextEditingController _likedFilter = TextEditingController();
  final TextEditingController _albumsFilter = TextEditingController();
  final TextEditingController _artistsFilter = TextEditingController();
  final ScrollController _playlistsScrollController = ScrollController();
  final ScrollController _radioScrollController = ScrollController();
  final ItemScrollController _genresItemScrollController =
      ItemScrollController();
  final ScrollController _artistsGridScrollController = ScrollController();
  final ItemScrollController _artistsItemScrollController =
      ItemScrollController();
  final ItemPositionsListener _artistsItemPositionsListener =
      ItemPositionsListener.create();
  final ItemScrollController _yearItemScrollController = ItemScrollController();
  final ItemPositionsListener _yearItemPositionsListener =
      ItemPositionsListener.create();
  // First visible index of the two positioned lists. They live here, in the
  // State that survives a layout class change, so a rebuilt list starts at the
  // same item (a PageStorageKey would restore a pixel offset relative to the
  // last jumped-to item and land on a different one).
  int _artistsFirstIndex = 0;
  int _yearFirstIndex = 0;
  // The two grids keep their PageStorageKey (it restores the pixels first);
  // these anchors then put the leading item back in the first row when the
  // column count or tile size changed.
  final GridScrollAnchor _albumsGridAnchor = GridScrollAnchor();
  final GridScrollAnchor _artistsGridAnchor = GridScrollAnchor();
  List<ArtistsTableData>? _cachedArtists;
  List<_ArtistListItem> _artistListItems = const <_ArtistListItem>[];
  Map<String, int> _artistLetterStartIndex = const <String, int>{};
  int _artistListColumns = 1;
  Map<String, GlobalKey> _artistGridSectionKeys = const <String, GlobalKey>{};
  String? _activeArtistLetter;
  bool _isArtistRailScrubbing = false;
  int _loadedAlbumPages = 1;
  String _lastVisibleAlbumSignature = '';
  List<AlbumsTableData>? _cachedAlbums;
  List<_YearListItem> _yearListItems = const <_YearListItem>[];
  List<AlbumYearSection>? _cachedYearSectionsSource;
  Map<String, int> _yearDecadeStartIndex = const <String, int>{};
  String? _activeYearDecade;
  bool _isYearRailScrubbing = false;
  bool _isGenreRailScrubbing = false;
  TabController? _tabController;
  // Keeps the tabs (and a focused filter field) when a rotation swaps the
  // phone and tablet scaffolds around them.
  final _bodyKey = GlobalKey();
  bool _synchronizingTabControllerFromSection = false;
  LibrarySection? _pendingSectionSync;
  late final ProviderSubscription<int> _libraryScrollSubscription;
  late final ProviderSubscription<bool> _downloadedOnlySubscription;
  late final ProviderSubscription<String?> _typeFilterDiagnosticsSubscription;
  late final ProviderSubscription<LibraryScrollDiagnosticsRequest?>
  _scrollDiagnosticsSubscription;
  int _lastLibraryScrollRequest = 0;

  @override
  void initState() {
    super.initState();
    _downloadedOnly = ref.read(downloadedOnlyFilterProvider);
    _albumsScrollController.addListener(_onAlbumsScroll);
    _artistsItemPositionsListener.itemPositions.addListener(
      _onArtistsViewportChanged,
    );
    _artistsGridScrollController.addListener(_onArtistsGridScrolled);
    _yearItemPositionsListener.itemPositions.addListener(
      _onYearViewportChanged,
    );
    _lastLibraryScrollRequest = ref.read(libraryScrollToTopRequestProvider);
    _libraryScrollSubscription = ref.listenManual<int>(
      libraryScrollToTopRequestProvider,
      (previous, next) {
        if (!mounted || next == _lastLibraryScrollRequest) {
          return;
        }
        _lastLibraryScrollRequest = next;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          _scrollCurrentTabToTop();
        });
      },
    );
    _downloadedOnlySubscription = ref.listenManual<bool>(
      downloadedOnlyFilterProvider,
      (previous, next) {
        if (!mounted || next == _downloadedOnly) {
          return;
        }
        setState(() {
          _downloadedOnly = next;
          _loadedAlbumPages = 1;
          _cachedAlbums = null;
          _yearListItems = const <_YearListItem>[];
          _cachedYearSectionsSource = null;
        });
      },
    );
    _typeFilterDiagnosticsSubscription = ref.listenManual<String?>(
      libraryTypeFilterDiagnosticsProvider,
      (previous, next) {
        if (!mounted || next == null) {
          return;
        }
        updateTypeFilter(next);
      },
    );
    _scrollDiagnosticsSubscription = ref.listenManual(
      libraryScrollDiagnosticsProvider,
      (previous, request) async {
        if (request == null) return;
        final controller = switch (ref.read(librarySectionProvider)) {
          LibrarySection.albums => _albumsScrollController,
          LibrarySection.liked => _likedScrollController,
          _ => null,
        };
        if (!mounted || controller == null || !controller.hasClients) {
          request.completed.completeError(
            StateError('Selected collection scroll view is not mounted'),
          );
          return;
        }
        try {
          final target = request.pixels.clamp(
            0.0,
            controller.position.maxScrollExtent,
          );
          await controller.animateTo(
            target,
            duration: const Duration(milliseconds: 250),
            curve: Curves.linear,
          );
          if (!mounted || !controller.hasClients) {
            throw StateError('Albums scroll view detached');
          }
          request.completed.complete(controller.offset);
        } on Object catch (error, stack) {
          request.completed.completeError(error, stack);
        }
      },
    );
  }

  @override
  void dispose() {
    _libraryScrollSubscription.close();
    _downloadedOnlySubscription.close();
    _typeFilterDiagnosticsSubscription.close();
    _scrollDiagnosticsSubscription.close();
    _tabController?.removeListener(_handleTabControllerTick);
    _tabController?.dispose();
    _albumsScrollController
      ..removeListener(_onAlbumsScroll)
      ..dispose();
    _likedScrollController.dispose();
    _downloadedScrollController.dispose();
    _likedFilter.dispose();
    _albumsFilter.dispose();
    _artistsFilter.dispose();
    _artistsGridScrollController
      ..removeListener(_onArtistsGridScrolled)
      ..dispose();
    _playlistsScrollController.dispose();
    _radioScrollController.dispose();
    _artistsItemPositionsListener.itemPositions.removeListener(
      _onArtistsViewportChanged,
    );
    _yearItemPositionsListener.itemPositions.removeListener(
      _onYearViewportChanged,
    );
    super.dispose();
  }

  Future<void> _refreshLibrary() => triggerLibrarySyncFromPull(ref);

  void _updateDownloadedOnly(bool value) {
    if (ref.read(downloadedOnlyFilterProvider) == value) {
      return;
    }
    ref.read(downloadedOnlyFilterProvider.notifier).enabled = value;
  }

  /// The Albums and Artists tabs' active filters: the typed query on desktop,
  /// else the tab's touch field. Each tab keeps its own text.
  String get _albumsQuery => activeFilterQuery(_albumsFilter.text);
  String get _artistsQuery => activeFilterQuery(_artistsFilter.text);

  void _onTouchFilterChanged(TextEditingController controller) =>
      setState(() => onTypeFilterChanged(cleared: controller.text.isEmpty));

  void _clearTouchFilter(TextEditingController controller) {
    controller.clear();
    clearTypeFilter();
  }

  /// [child] under the page's touch toolbar. Desktop uses type-to-filter and
  /// an empty library has nothing to search, so [show] is false there; a
  /// hidden toolbar must not keep filtering content that appears later.
  Widget _withTouchToolbar({
    required bool show,
    required TextEditingController controller,
    required String hint,
    required String? count,
    required Widget child,
    List<Widget> actions = const <Widget>[],
    List<LibraryActiveFilter> filters = const <LibraryActiveFilter>[],
    double? inset,
    LibrarySection? desktopSection,
    List<Widget> desktopActions = const <Widget>[],
    bool desktopList = false,
  }) {
    if (desktopSection != null) {
      return LibraryDesktopPage(
        title: librarySectionLabel(
          AppLocalizations.of(context)!,
          desktopSection,
        ),
        count: count,
        controller: controller,
        hint: hint,
        typedQuery: typeFilterQuery,
        onChanged: (_) => _onTouchFilterChanged(controller),
        onClear: () => _clearTouchFilter(controller),
        onClearTyped: clearTypeFilter,
        actions: desktopActions,
        inset: inset,
        capWidth: desktopList,
        child: child,
      );
    }
    if (!show) {
      if (controller.text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          controller.clear();
          setState(() {});
        });
      }
      return child;
    }
    return Column(
      children: <Widget>[
        LibraryToolbar(
          count: count,
          controller: controller,
          hint: hint,
          onChanged: (_) => _onTouchFilterChanged(controller),
          onClear: () => _clearTouchFilter(controller),
          actions: actions,
          filters: filters,
          inset: inset,
        ),
        Expanded(child: child),
      ],
    );
  }

  /// The Liked and Downloaded pills of a desktop toolbar.
  List<Widget> _desktopPills(
    AppLocalizations l10n, {
    required bool liked,
    required ValueChanged<bool> onLiked,
  }) => <Widget>[
    LibraryFilterPill(
      key: const ValueKey<String>('libraryPillLiked'),
      label: l10n.libraryLikedOnlyFilter,
      icon: Icons.favorite_border_outlined,
      selectedIcon: Icons.favorite,
      selected: liked,
      onChanged: onLiked,
    ),
    LibraryFilterPill(
      key: const ValueKey<String>('libraryPillDownloaded'),
      label: l10n.libraryDownloadedOnlyFilter,
      icon: Icons.download_outlined,
      selectedIcon: Icons.download_done,
      selected: _downloadedOnly,
      onChanged: _updateDownloadedOnly,
    ),
  ];

  /// The active Liked and Downloaded filters as the toolbar's removable chips.
  List<LibraryActiveFilter> _activeFilters(
    AppLocalizations l10n, {
    bool liked = false,
    VoidCallback? onRemoveLiked,
    bool downloaded = false,
  }) => <LibraryActiveFilter>[
    if (liked && onRemoveLiked != null)
      LibraryActiveFilter(
        key: const ValueKey<String>('libraryActiveFilterLiked'),
        label: l10n.libraryLikedOnlyFilter,
        onRemove: onRemoveLiked,
      ),
    if (downloaded)
      LibraryActiveFilter(
        key: const ValueKey<String>('libraryActiveFilterDownloaded'),
        label: l10n.libraryDownloadedOnlyFilter,
        onRemove: () => _updateDownloadedOnly(false),
      ),
  ];

  /// Gives an empty, filtered Library result a direct path back to content.
  /// A filter should never strand people on an otherwise indistinguishable
  /// empty state.
  /// Each tab owns its search text, so the caller says which one it may clear.
  Widget? _buildClearFiltersAction({
    bool includesLikedOnly = false,
    bool includesAlbumsLiked = false,
    bool includesAlbumsText = false,
    bool includesArtistsText = false,
  }) {
    final hasActiveFilters =
        _downloadedOnly ||
        (includesAlbumsLiked && _albumsLikedOnly) ||
        typeFilterQuery.isNotEmpty ||
        (includesAlbumsText && _albumsQuery.isNotEmpty) ||
        (includesArtistsText && _artistsQuery.isNotEmpty) ||
        (includesLikedOnly && _artistsLikedOnly);
    if (!hasActiveFilters) {
      return null;
    }
    final l10n = AppLocalizations.of(context)!;
    return FilledButton.tonalIcon(
      style: NavisColorStyleData.tonalStyleOf(context),
      key: const ValueKey<String>('libraryClearFiltersAction'),
      onPressed: () {
        if (includesAlbumsText) {
          _albumsFilter.clear();
        }
        if (includesArtistsText) {
          _artistsFilter.clear();
        }
        clearTypeFilter();
        if (includesLikedOnly) {
          setState(() => _artistsLikedOnly = false);
        }
        if (includesAlbumsLiked) {
          _setAlbumsLikedOnly(false);
        }
        _updateDownloadedOnly(false);
      },
      icon: const Icon(Icons.filter_alt_off_outlined),
      label: Text(l10n.libraryClearFiltersAction),
    );
  }

  // Type-to-filter keys, query and badge/overlay come from [TypeToFilter].

  /// The shell keeps this branch mounted under detail pages: only the root
  /// (nothing to pop) takes keystrokes.
  @override
  bool get typeFilterPageActive {
    final nav = Navigator.maybeOf(context, rootNavigator: false);
    return nav == null || !nav.canPop();
  }

  @override
  void onTypeFilterChanged({required bool cleared}) {
    _cachedArtists = null; // invalidate artist cache so grouping rebuilds
    _cachedYearSectionsSource = null; // invalidate year cache
    if (cleared) {
      _cachedAlbums = null;
      _yearListItems = const <_YearListItem>[];
    }
  }

  void _animateScrollControllerToTop(ScrollController controller) {
    if (!controller.hasClients) {
      return;
    }

    final position = controller.position;
    if (!position.hasContentDimensions) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        _animateScrollControllerToTop(controller);
      });
      return;
    }

    if (position.pixels <= position.minScrollExtent) {
      return;
    }

    controller.animateTo(
      position.minScrollExtent,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  /// Scrolls whichever tab is currently selected back to the top.
  void _scrollCurrentTabToTop() {
    final sections = ref.read(visibleLibrarySectionsProvider);
    if (sections.isEmpty) {
      return;
    }
    final tab = (_tabController?.index ?? 0).clamp(0, sections.length - 1);
    _scrollSectionToTop(sections[tab]);
  }

  void _scrollSectionToTop(LibrarySection section) {
    switch (section) {
      case LibrarySection.albums:
        if (_albumSort == _AlbumSort.byYear) {
          if (_yearItemScrollController.isAttached) {
            unawaited(
              _yearItemScrollController.scrollTo(
                index: 0,
                duration: const Duration(milliseconds: 450),
                curve: Curves.easeOutCubic,
              ),
            );
          }
        } else {
          _animateScrollControllerToTop(_albumsScrollController);
        }
        return;
      case LibrarySection.liked:
        _animateScrollControllerToTop(_likedScrollController);
        return;
      case LibrarySection.artists:
        if (_artistsItemScrollController.isAttached) {
          unawaited(
            _artistsItemScrollController.scrollTo(
              index: 0,
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
            ),
          );
        }
        return;
      case LibrarySection.genres:
        if (_genresItemScrollController.isAttached) {
          unawaited(
            _genresItemScrollController.scrollTo(
              index: 0,
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
            ),
          );
        }
        return;
      case LibrarySection.playlists:
        _animateScrollControllerToTop(_playlistsScrollController);
        return;
      case LibrarySection.radio:
        _animateScrollControllerToTop(_radioScrollController);
        return;
      case LibrarySection.downloaded:
        _animateScrollControllerToTop(_downloadedScrollController);
        return;
    }
  }

  int _tabIndexForSection(
    LibrarySection section,
    List<LibrarySection> visibleSections,
  ) {
    final index = visibleSections.indexOf(section);
    if (index >= 0) {
      return index;
    }
    return 0;
  }

  LibrarySection _sectionForTabIndex(
    int tabIndex,
    List<LibrarySection> visibleSections,
  ) {
    if (tabIndex >= 0 && tabIndex < visibleSections.length) {
      return visibleSections[tabIndex];
    }
    return LibrarySection.albums;
  }

  Widget _tabForSection(AppLocalizations l10n, LibrarySection section) {
    return Tab(text: librarySectionLabel(l10n, section));
  }

  Widget _viewForSection(
    BuildContext context,
    LibrarySection section, {
    required bool desktopMode,
  }) {
    return switch (section) {
      LibrarySection.albums => _buildAlbumsTab(
        context,
        desktopMode: desktopMode,
      ),
      LibrarySection.liked => _buildLikedTab(context, desktopMode: desktopMode),
      LibrarySection.artists => _buildArtistsTab(
        context,
        desktopMode: desktopMode,
      ),
      LibrarySection.genres => _LibraryGenresTab(
        itemScrollController: _genresItemScrollController,
        typeFilterQuery: typeFilterQuery,
        onClearTypeFilter: clearTypeFilter,
        onRailScrubbing: (value) =>
            setState(() => _isGenreRailScrubbing = value),
      ),
      LibrarySection.playlists => _LibraryPlaylistsTab(
        scrollController: _playlistsScrollController,
        typeFilterQuery: typeFilterQuery,
        onClearTypeFilter: clearTypeFilter,
      ),
      LibrarySection.radio => RadioTabContent(
        scrollController: _radioScrollController,
        typeFilterQuery: typeFilterQuery,
        onClearTypeFilter: clearTypeFilter,
      ),
      LibrarySection.downloaded => DownloadedTabContent(
        scrollController: _downloadedScrollController,
        typeFilterQuery: typeFilterQuery,
        onClearTypeFilter: clearTypeFilter,
      ),
    };
  }

  /// Picker selection. Reads the controller now: it is replaced when the page
  /// set changes, so one captured when the picker opened can be disposed.
  void _selectLibraryPage(LibrarySection section) {
    if (!mounted) return;
    final index = ref.read(visibleLibrarySectionsProvider).indexOf(section);
    if (index < 0) return;
    _tabController?.animateTo(
      index,
      duration: MotionPolicy.of(context).navigationForward,
    );
  }

  void _handleTabControllerTick() {
    final controller = _tabController;
    if (controller == null ||
        controller.indexIsChanging ||
        _synchronizingTabControllerFromSection) {
      return;
    }
    final sections = ref.read(visibleLibrarySectionsProvider);
    if (sections.isEmpty) {
      return;
    }
    final section = _sectionForTabIndex(controller.index, sections);
    _scheduleSectionSync(section);
  }

  void _scheduleSectionSync(LibrarySection section) {
    if (!mounted || _pendingSectionSync == section) {
      return;
    }
    _pendingSectionSync = section;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final pending = _pendingSectionSync;
      _pendingSectionSync = null;
      if (pending == null || ref.read(librarySectionProvider) == pending) {
        return;
      }
      ref.read(librarySectionProvider.notifier).setSection(pending);
      NavService.recordLibrarySection(context, pending);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final visibleSections = ref.watch(visibleLibrarySectionsProvider);
    if (visibleSections.isEmpty) {
      _disposeTabController();
      return _buildNoLibraryPagesScaffold(context, adaptiveContext);
    }
    final tabCount = visibleSections.length;
    final desktopMode = adaptiveContext.useDesktopShell;
    final adaptiveLayoutClass = adaptiveContext.adaptiveLayoutClass;
    final selectedSection = ref.watch(librarySectionProvider);
    final tabletMode =
        !desktopMode && adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
    // A short window (landscape phone) drops the title for the tab bar alone.
    final shortChrome = adaptiveContext.useShortHeightChrome;
    // The shell reports whether its sidebar shows the section links; when it
    // does not, this page shows its own section bar.
    final useWideLibraryNavigation =
        LibrarySectionNavigationScope.sidebarShowsSections(context);
    final tabController = _ensureTabController(tabCount);
    final desiredTabIndex = _tabIndexForSection(
      selectedSection,
      visibleSections,
    );
    if (tabController.index != desiredTabIndex &&
        !tabController.indexIsChanging) {
      _synchronizingTabControllerFromSection = true;
      try {
        tabController.index = desiredTabIndex;
      } finally {
        _synchronizingTabControllerFromSection = false;
      }
    }
    final activeSection = _sectionForTabIndex(
      tabController.index,
      visibleSections,
    );
    // A picker animation reaches the route and provider once, when it ends.
    if (selectedSection != activeSection && !tabController.indexIsChanging) {
      _scheduleSectionSync(activeSection);
    }
    // Short windows keep a section tab bar; touch pages otherwise get the
    // title picker and dashes.
    final pickerChrome = !desktopMode && !shortChrome;
    // A bar that is not scrollable gives every tab an equal share, so the
    // widest label decides whether they all fit. [width] is the page's own
    // width, not the screen's: beside a rail the page is much narrower.
    TabBar tabBarFor(double width) {
      final horizontalLabelPadding = tabletMode ? 40.0 : 32.0;
      final useScrollableTabs = !tabLabelsFit(
        context,
        [
          for (final section in visibleSections)
            librarySectionLabel(l10n, section),
        ],
        width,
        horizontalLabelPadding,
      );
      return TabBar(
        controller: tabController,
        isScrollable: useScrollableTabs,
        tabAlignment: useScrollableTabs
            ? TabAlignment.start
            : TabAlignment.fill,
        labelPadding: tabletMode
            ? const EdgeInsets.symmetric(horizontal: 20)
            : null,
        tabs: <Widget>[
          for (final section in visibleSections) _tabForSection(l10n, section),
        ],
      );
    }

    final bodyContent = Stack(
      key: _bodyKey,
      children: <Widget>[
        Column(
          children: <Widget>[
            const LibrarySyncFailedCard(),
            ?typeFilterBadge(),
            Expanded(
              child: TabBarView(
                controller: tabController,
                physics:
                    (_isArtistRailScrubbing ||
                        _isYearRailScrubbing ||
                        _isGenreRailScrubbing)
                    ? const NeverScrollableScrollPhysics()
                    : pickerChrome
                    ? const BouncingScrollPhysics()
                    : const PageScrollPhysics(),
                children: <Widget>[
                  for (final section in visibleSections)
                    _viewForSection(context, section, desktopMode: desktopMode),
                ],
              ),
            ),
          ],
        ),
        // Type-to-filter: large typography overlay with dimming
        ?typeFilterOverlay(),
      ],
    );

    if (desktopMode) {
      final colors = Theme.of(context).colorScheme;
      // With the sections in the sidebar the page is one continuous
      // workspace; otherwise a toolbar carries the title and section tabs.
      final toolbarTrailing = useWideLibraryNavigation
          ? (DesktopNavigationPresentationScope.iconsOnlyOf(context)
                ? Text(
                    librarySectionLabel(l10n, activeSection),
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: colors.onSurfaceVariant),
                  )
                : null)
          : TabBar(
              key: const ValueKey<String>('libraryDesktopSectionTabs'),
              controller: tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              dividerColor: Colors.transparent,
              tabs: <Widget>[
                for (final section in visibleSections)
                  _tabForSection(l10n, section),
              ],
            );
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: DesktopFrame(
            layoutClass: resolveDesktopLayoutClass(
              MediaQuery.sizeOf(context).width,
            ),
            // Without the toolbar the first row would touch the window edge.
            padding: toolbarTrailing == null
                ? const EdgeInsets.only(top: NavisSpace.md)
                : EdgeInsets.zero,
            child: toolbarTrailing == null
                ? bodyContent
                : Column(
                    children: <Widget>[
                      Material(
                        key: const ValueKey<String>(
                          'libraryDesktopWorkspaceToolbar',
                        ),
                        color: colors.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                          child: Row(
                            children: <Widget>[
                              Text(
                                l10n.libraryTitle,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(width: 16),
                              Flexible(child: toolbarTrailing),
                            ],
                          ),
                        ),
                      ),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: colors.outlineVariant.withValues(alpha: 0.35),
                      ),
                      Expanded(child: bodyContent),
                    ],
                  ),
          ),
        ),
      );
    }

    if (pickerChrome) {
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _LibraryPageHeader(
                controller: tabController,
                sections: visibleSections,
                tablet: tabletMode,
                onSelect: _selectLibraryPage,
                onEditPages: () =>
                    NavService.openLibraryPagesSettings(context, ref),
              ),
              Expanded(child: bodyContent),
            ],
          ),
        ),
      );
    }

    // Short window (landscape phone): no room for the header, tab bar alone.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Only for the height; the tabs below size to the Expanded slot, which
        // the sync ring narrows by 48 dp while it shows.
        final tabs = tabBarFor(constraints.maxWidth);
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: 0,
            automaticallyImplyLeading: false,
            bottom: PreferredSize(
              preferredSize: tabs.preferredSize,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, slot) => tabBarFor(slot.maxWidth),
                    ),
                  ),
                  const OfflineGlyph(),
                  const LibrarySyncRing(),
                ],
              ),
            ),
          ),
          body: bodyContent,
        );
      },
    );
  }

  TabController _ensureTabController(int tabCount) {
    final existing = _tabController;
    if (existing == null) {
      final created = TabController(length: tabCount, vsync: this);
      created.addListener(_handleTabControllerTick);
      _tabController = created;
      return created;
    }
    if (existing.length == tabCount) {
      return existing;
    }
    final nextIndex = existing.index.clamp(0, tabCount - 1);
    existing.removeListener(_handleTabControllerTick);
    existing.dispose();
    final replaced = TabController(
      length: tabCount,
      vsync: this,
      initialIndex: nextIndex,
    );
    replaced.addListener(_handleTabControllerTick);
    _tabController = replaced;
    return replaced;
  }

  void _disposeTabController() {
    final existing = _tabController;
    if (existing == null) {
      return;
    }
    existing.removeListener(_handleTabControllerTick);
    existing.dispose();
    _tabController = null;
  }

  Widget _buildNoLibraryPagesScaffold(
    BuildContext context,
    AdaptiveContext adaptiveContext,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final desktopMode = adaptiveContext.useDesktopShell;
    final adaptiveLayoutClass = adaptiveContext.adaptiveLayoutClass;
    final tabletMode =
        !desktopMode && adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
    final content = EmptyState(
      title: l10n.libraryNoPagesEnabledTitle,
      subtitle: l10n.libraryNoPagesEnabledSubtitle,
      icon: Icons.visibility_off_outlined,
      action: FilledButton.tonalIcon(
        style: NavisColorStyleData.tonalStyleOf(context),
        onPressed: () => NavService.openLibraryPagesSettings(context, ref),
        icon: const Icon(Icons.tune_outlined),
        label: Text(l10n.libraryNoPagesEnabledAction),
      ),
    );

    if (desktopMode) {
      final colors = Theme.of(context).colorScheme;
      final showDesktopWorkspaceHeader =
          DesktopNavigationPresentationScope.iconsOnlyOf(context);
      return Scaffold(
        body: SafeArea(
          child: DesktopFrame(
            layoutClass: resolveDesktopLayoutClass(
              MediaQuery.sizeOf(context).width,
            ),
            padding: showDesktopWorkspaceHeader
                ? EdgeInsets.zero
                : const EdgeInsets.only(top: NavisSpace.md),
            child: showDesktopWorkspaceHeader
                ? Column(
                    children: <Widget>[
                      Material(
                        color: colors.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                          child: Text(
                            l10n.libraryTitle,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: colors.outlineVariant.withValues(alpha: 0.35),
                      ),
                      Expanded(child: content),
                    ],
                  )
                : content,
          ),
        ),
      );
    }

    if (tabletMode) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.libraryTitle)),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(),
            child: content,
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.libraryTitle)),
      body: content,
    );
  }

  Widget _buildArtistsTab(BuildContext context, {required bool desktopMode}) {
    final l10n = AppLocalizations.of(context)!;
    final isGridMode = ref.watch(artistViewModeProvider) == 'grid';
    final toolbarShown =
        !desktopMode &&
        ref.watch(artistsProvider).asData?.value.isNotEmpty != false;
    return _withTouchToolbar(
      show: toolbarShown,
      desktopSection: desktopMode ? LibrarySection.artists : null,
      desktopList: !isGridMode,
      desktopActions: <Widget>[
        ..._desktopPills(
          l10n,
          liked: _artistsLikedOnly,
          onLiked: (value) => setState(() => _artistsLikedOnly = value),
        ),
        _artistViewPair(l10n, isGridMode),
      ],
      // Touch list rows start at 16; grids and the desktop table sit on the
      // page inset.
      inset: isGridMode || desktopMode ? null : 16,
      controller: _artistsFilter,
      hint: l10n.libraryArtistsFilterHint,
      count: libraryCountLabel(
        l10n.libraryCountArtists,
        ref.watch(librarySectionCountProvider(LibrarySection.artists)),
      ),
      actions: <Widget>[
        _artistViewToggle(l10n, isGridMode),
        LikedDownloadedFilterButton(
          toolbar: true,
          buttonKey: const ValueKey<String>('libraryFilterButton'),
          likedOnly: _artistsLikedOnly,
          downloadedOnly: _downloadedOnly,
          onLikedOnlyChanged: (value) =>
              setState(() => _artistsLikedOnly = value),
          onDownloadedOnlyChanged: _updateDownloadedOnly,
        ),
      ],
      filters: _activeFilters(
        l10n,
        liked: _artistsLikedOnly,
        onRemoveLiked: () => setState(() => _artistsLikedOnly = false),
        downloaded: _downloadedOnly,
      ),
      child: _buildArtistsContent(context, desktopMode: desktopMode),
    );
  }

  Widget _artistListRow(BuildContext context, ArtistsTableData artist) =>
      ArtistCard(
        key: ValueKey<String>('list-artist-${artist.id}'),
        artist: artist,
        onTap: () => NavService.openArtistDetail(context, ref, artist.id),
        onLongPress: () => _showArtistActions(context, artist.id),
        onMorePressed: (anchor) =>
            _showArtistActions(context, artist.id, anchor: anchor),
        onSecondaryTapDown: (details) => _showArtistActions(
          context,
          artist.id,
          anchor: details.globalPosition,
        ),
        onStarToggled: () => _toggleArtistStar(artist),
      );

  Widget _artistTableRow(
    BuildContext context,
    ArtistsTableData artist,
    List<LibraryTableColumn> columns,
    EdgeInsetsGeometry padding,
  ) => ArtistTableRow(
    key: ValueKey<String>('table-artist-${artist.id}'),
    artist: artist,
    columns: columns,
    padding: padding,
    onTap: () => NavService.openArtistDetail(context, ref, artist.id),
    onSecondaryTapDown: (details) =>
        _showArtistActions(context, artist.id, anchor: details.globalPosition),
    onMore: (anchor) => _showArtistActions(context, artist.id, anchor: anchor),
  );

  Future<void> _setArtistViewMode(String mode) =>
      ref.read(navisDatabaseProvider).appSettingsDao.updateArtistViewMode(mode);

  /// The touch List/Grid switch; its icon shows the other mode.
  Widget _viewToggle(
    bool isGridMode, {
    required String listTooltip,
    required String gridTooltip,
    required ValueChanged<String> onMode,
  }) {
    return IconButton(
      icon: Icon(isGridMode ? Icons.view_list : Icons.grid_view),
      tooltip: isGridMode ? listTooltip : gridTooltip,
      onPressed: () => onMode(isGridMode ? 'list' : 'grid'),
    );
  }

  /// The desktop List/Grid pair; the active mode is highlighted.
  Widget _viewPair(
    bool isGridMode, {
    required String listTooltip,
    required String gridTooltip,
    required String listLabel,
    required String gridLabel,
    required ValueChanged<String> onMode,
  }) {
    Widget button({required bool grid}) {
      final selected = grid == isGridMode;
      final icon = Icon(grid ? Icons.grid_view : Icons.view_list);
      // The active mode names itself; the other one says what a press does.
      final tooltip = selected
          ? (grid ? gridLabel : listLabel)
          : (grid ? gridTooltip : listTooltip);
      void onPressed() => onMode(grid ? 'grid' : 'list');
      return selected
          ? IconButton.filledTonal(
              tooltip: tooltip,
              isSelected: true,
              onPressed: onPressed,
              icon: icon,
            )
          : IconButton(tooltip: tooltip, onPressed: onPressed, icon: icon);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[button(grid: false), button(grid: true)],
    );
  }

  Widget _artistViewToggle(AppLocalizations l10n, bool isGridMode) =>
      _viewToggle(
        isGridMode,
        listTooltip: l10n.librarySwitchToArtistList,
        gridTooltip: l10n.librarySwitchToArtistGrid,
        onMode: _setArtistViewMode,
      );

  Widget _artistViewPair(AppLocalizations l10n, bool isGridMode) => _viewPair(
    isGridMode,
    listTooltip: l10n.librarySwitchToArtistList,
    gridTooltip: l10n.librarySwitchToArtistGrid,
    listLabel: l10n.appearanceArtistViewModeList,
    gridLabel: l10n.appearanceArtistViewModeGrid,
    onMode: _setArtistViewMode,
  );

  Widget _albumViewToggle(AppLocalizations l10n, bool isGridMode) =>
      _viewToggle(
        isGridMode,
        listTooltip: l10n.librarySwitchToAlbumList,
        gridTooltip: l10n.librarySwitchToAlbumGrid,
        onMode: (mode) => ref.read(albumViewModeProvider.notifier).mode = mode,
      );

  Widget _albumViewPair(AppLocalizations l10n, bool isGridMode) => _viewPair(
    isGridMode,
    listTooltip: l10n.librarySwitchToAlbumList,
    gridTooltip: l10n.librarySwitchToAlbumGrid,
    listLabel: l10n.appearanceArtistViewModeList,
    gridLabel: l10n.appearanceArtistViewModeGrid,
    onMode: (mode) => ref.read(albumViewModeProvider.notifier).mode = mode,
  );

  Widget _buildArtistsContent(
    BuildContext context, {
    required bool desktopMode,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final artists = ref.watch(
      _artistsLikedOnly ? likedArtistsProvider : artistsProvider,
    );
    final isGridMode = ref.watch(artistViewModeProvider) == 'grid';
    // Watch downloaded content IDs so filter updates reactively.
    if (_downloadedOnly) {
      ref.watch(downloadedContentIdsProvider);
    }

    return Column(
      children: <Widget>[
        Expanded(
          child: NavisRefreshIndicator(
            onRefresh: _refreshLibrary,
            child: artists.when(
              data: (items) {
                final filteredItems = _downloadedOnly
                    ? _filterDownloadedArtists(items)
                    : items;
                final typeFiltered = _artistsQuery.isEmpty
                    ? filteredItems
                    : filteredItems
                          .where(
                            (a) => searchTextMatches(
                              normalizeSearchText(_artistsQuery),
                              [a.name],
                            ),
                          )
                          .toList(growable: false);
                if (typeFiltered.isEmpty) {
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: <Widget>[
                      EmptyState(
                        title: _artistsQuery.isNotEmpty
                            ? l10n.libraryFilterNoResults(_artistsQuery)
                            : _artistsLikedOnly
                            ? l10n.libraryLikedOnlyEmptyTitle
                            : _downloadedOnly
                            ? l10n.libraryDownloadedOnlyEmpty
                            : l10n.libraryArtistsEmptyTitle,
                        subtitle: _artistsQuery.isNotEmpty
                            ? null
                            : _artistsLikedOnly
                            ? l10n.libraryLikedOnlyEmptySubtitle
                            : _downloadedOnly
                            ? l10n.libraryDownloadedOnlyEmptySubtitle
                            : l10n.libraryArtistsEmptySubtitle,
                        icon: _artistsQuery.isNotEmpty
                            ? Icons.search_off
                            : _artistsLikedOnly
                            ? Icons.favorite_border_outlined
                            : _downloadedOnly
                            ? Icons.download_done_outlined
                            : Icons.person_outline,
                        action: _buildClearFiltersAction(
                          includesLikedOnly: true,
                          includesArtistsText: true,
                        ),
                      ),
                    ],
                  );
                }

                if (isGridMode) {
                  _ensureArtistListCache(
                    typeFiltered,
                    columns: _artistListColumns,
                  );
                  // When a type-filter query is active, enhance the alphabet
                  // rail to show the specific letters/prefixes available.
                  final letters = _artistLetterStartIndex.keys.toList(
                    growable: false,
                  );
                  return Stack(
                    children: <Widget>[
                      _buildArtistsGrid(context, typeFiltered),
                      Positioned(
                        right: 0,
                        top: 8,
                        bottom: 8,
                        child: _SectionRail(
                          railKey: const Key('artistAlphabetRail'),
                          activeLabelKey: const Key('artistRailActiveLetter'),
                          labels: letters,
                          activeLabel: _activeArtistLetter,
                          onLabelSelected: _scrollToArtistLetter,
                          onInteractionStart: () {
                            if (_isArtistRailScrubbing) {
                              return;
                            }
                            setState(() => _isArtistRailScrubbing = true);
                          },
                          onInteractionEnd: () {
                            if (!_isArtistRailScrubbing) {
                              return;
                            }
                            setState(() => _isArtistRailScrubbing = false);
                          },
                        ),
                      ),
                      if (_isArtistRailScrubbing && _activeArtistLetter != null)
                        _RailOverlay(
                          overlayKey: const Key('artistAlphabetOverlay'),
                          label: _activeArtistLetter!,
                        ),
                    ],
                  );
                }

                return LayoutBuilder(
                  builder: (context, constraints) {
                    // The desktop table has one column; touch lists have two
                    // from 900 wide.
                    final columns = desktopMode
                        ? 1
                        : libraryListColumns(constraints.maxWidth);
                    _ensureArtistListCache(typeFiltered, columns: columns);
                    final letters = _artistLetterStartIndex.keys.toList(
                      growable: false,
                    );
                    final inset = ContentLayout.padding(constraints.maxWidth);
                    final tableColumns = artistTableColumns(l10n);
                    final tablePadding = EdgeInsets.symmetric(
                      horizontal: inset,
                    );
                    final railGap = 28 + sectionRailEndGap(context);
                    final list = Stack(
                      children: <Widget>[
                        DockInsetBuilder(
                          builder: (context, dockInset) =>
                              ScrollablePositionedList.builder(
                                // A new column count restarts the list at the item
                                // the old one showed first.
                                key: ValueKey<int>(columns),
                                itemCount: _artistListItems.length,
                                initialScrollIndex: _artistsFirstIndex.clamp(
                                  0,
                                  _artistListItems.length - 1,
                                ),
                                itemScrollController:
                                    _artistsItemScrollController,
                                itemPositionsListener:
                                    _artistsItemPositionsListener,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding:
                                    EdgeInsets.only(
                                      bottom: 16,
                                      right: railGap,
                                    ) +
                                    EdgeInsets.only(bottom: dockInset),
                                itemBuilder: (context, index) {
                                  final item = _artistListItems[index];
                                  if (item.artist == null) {
                                    return Padding(
                                      padding: desktopMode
                                          ? EdgeInsets.fromLTRB(
                                              inset,
                                              12,
                                              inset,
                                              4,
                                            )
                                          : const EdgeInsets.fromLTRB(
                                              16,
                                              12,
                                              16,
                                              4,
                                            ),
                                      child: Text(
                                        item.letter,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                    );
                                  }
                                  return RepaintBoundary(
                                    child: desktopMode
                                        ? _artistTableRow(
                                            context,
                                            item.artist!,
                                            tableColumns,
                                            tablePadding,
                                          )
                                        : LibraryListCellRow(
                                            columns: columns,
                                            cells: <Widget>[
                                              _artistListRow(
                                                context,
                                                item.artist!,
                                              ),
                                              if (item.second != null)
                                                _artistListRow(
                                                  context,
                                                  item.second!,
                                                ),
                                            ],
                                          ),
                                  );
                                },
                              ),
                        ),
                        Positioned(
                          right: 0,
                          top: 8,
                          bottom: 8,
                          child: _SectionRail(
                            railKey: const Key('artistAlphabetRail'),
                            activeLabelKey: const Key('artistRailActiveLetter'),
                            labels: letters,
                            activeLabel: _activeArtistLetter,
                            onLabelSelected: _scrollToArtistLetter,
                            onInteractionStart: () {
                              if (_isArtistRailScrubbing) {
                                return;
                              }
                              setState(() => _isArtistRailScrubbing = true);
                            },
                            onInteractionEnd: () {
                              if (!_isArtistRailScrubbing) {
                                return;
                              }
                              setState(() => _isArtistRailScrubbing = false);
                            },
                          ),
                        ),
                        if (_isArtistRailScrubbing &&
                            _activeArtistLetter != null)
                          _RailOverlay(
                            overlayKey: const Key('artistAlphabetOverlay'),
                            label: _activeArtistLetter!,
                          ),
                      ],
                    );
                    if (!desktopMode) return list;
                    return Column(
                      children: <Widget>[
                        Padding(
                          padding: EdgeInsets.only(right: railGap),
                          child: LibraryTableHeader(
                            columns: tableColumns,
                            actionsWidth: kLibraryTableArtistActions,
                            padding: tablePadding,
                          ),
                        ),
                        Expanded(child: list),
                      ],
                    );
                  },
                );
              },
              loading: () => ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const <Widget>[
                  _LoadingListPlaceholder(),
                  _LoadingListPlaceholder(),
                  _LoadingListPlaceholder(),
                ],
              ),
              error: (error, _) => ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: <Widget>[
                  ErrorState(
                    title: l10n.libraryArtistsErrorTitle,
                    onRetry: _refreshLibrary,
                    retryLabel: l10n.commonRetry,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAlbumsTab(BuildContext context, {required bool desktopMode}) {
    final l10n = AppLocalizations.of(context)!;
    final totalAlbums = ref.watch(albumCountProvider).asData?.value;
    final isGridMode = ref.watch(albumViewModeProvider) == 'grid';
    return _withTouchToolbar(
      show: !desktopMode && totalAlbums != 0,
      desktopSection: desktopMode ? LibrarySection.albums : null,
      desktopList: _albumSort == _AlbumSort.byYear || !isGridMode,
      desktopActions: <Widget>[
        ..._desktopPills(
          l10n,
          liked: _albumsLikedOnly,
          onLiked: _setAlbumsLikedOnly,
        ),
        _albumSortMenu(l10n),
        _albumViewPair(l10n, isGridMode),
      ],
      // Touch list rows line up with the toolbar at 16, like the Artists list.
      inset: !isGridMode && !desktopMode ? 16 : null,
      controller: _albumsFilter,
      hint: l10n.libraryAlbumsFilterHint,
      count: libraryCountLabel(
        l10n.libraryCountAlbums,
        ref.watch(librarySectionCountProvider(LibrarySection.albums)),
      ),
      actions: <Widget>[
        _albumViewToggle(l10n, isGridMode),
        LikedDownloadedFilterButton(
          toolbar: true,
          buttonKey: const ValueKey<String>('libraryFilterButton'),
          sortOptions: <FilterSortOption>[
            for (final (sort, label) in <(_AlbumSort, String)>[
              (_AlbumSort.recentlyAdded, l10n.librarySortRecentlyAdded),
              (_AlbumSort.newest, l10n.librarySortNewest),
              (_AlbumSort.name, l10n.librarySortName),
              (_AlbumSort.artist, l10n.librarySortArtist),
              (_AlbumSort.byYear, l10n.librarySortByYear),
            ])
              FilterSortOption(
                key: ValueKey<String>('libraryAlbumSort-${sort.name}'),
                label: label,
                selected: _albumSort == sort,
                onSelected: () => _setAlbumSort(sort),
              ),
          ],
          likedOnly: _albumsLikedOnly,
          downloadedOnly: _downloadedOnly,
          onLikedOnlyChanged: _setAlbumsLikedOnly,
          onDownloadedOnlyChanged: _updateDownloadedOnly,
        ),
      ],
      filters: _activeFilters(
        l10n,
        liked: _albumsLikedOnly,
        onRemoveLiked: () => _setAlbumsLikedOnly(false),
        downloaded: _downloadedOnly,
      ),
      child: _buildAlbumsContent(context, desktopMode: desktopMode),
    );
  }

  void _setAlbumSort(_AlbumSort value) =>
      _resetAlbums(() => _albumSort = value);

  /// The Albums Liked filter swaps the list's source: like a sort change it
  /// drops the cached list and paging, so the old rows never flash.
  void _setAlbumsLikedOnly(bool value) {
    if (value == _albumsLikedOnly) return;
    _resetAlbums(() => _albumsLikedOnly = value);
  }

  void _resetAlbums(VoidCallback change) {
    setState(() {
      change();
      _loadedAlbumPages = 1;
      _cachedAlbums = null;
      _yearListItems = const <_YearListItem>[];
      _cachedYearSectionsSource = null;
    });
    if (_albumsScrollController.hasClients) {
      _albumsScrollController.jumpTo(0);
    }
  }

  /// The desktop toolbar's sort menu (touch has the same options in the funnel).
  Widget _albumSortMenu(AppLocalizations l10n) {
    return NavisMenuPicker<_AlbumSort>(
      key: const ValueKey<String>('libraryAlbumSortControl'),
      label: l10n.sortPillLabel,
      value: _albumSort,
      options: <NavisMenuOption<_AlbumSort>>[
        for (final (sort, label) in <(_AlbumSort, String)>[
          (_AlbumSort.recentlyAdded, l10n.librarySortRecentlyAdded),
          (_AlbumSort.newest, l10n.librarySortNewest),
          (_AlbumSort.name, l10n.librarySortName),
          (_AlbumSort.artist, l10n.librarySortArtist),
          (_AlbumSort.byYear, l10n.librarySortByYear),
        ])
          NavisMenuOption(value: sort, label: label),
      ],
      onSelected: _setAlbumSort,
    );
  }

  Widget _buildAlbumsContent(
    BuildContext context, {
    required bool desktopMode,
  }) {
    final l10n = AppLocalizations.of(context)!;
    // By Year keeps its sectioned cards in either view mode.
    if (_albumSort == _AlbumSort.byYear) {
      return _buildAlbumsByYearTab(context);
    }
    final listMode = ref.watch(albumViewModeProvider) == 'list';

    final pageSize = ref.watch(albumPageSizeProvider);
    final totalAlbumsAsync = ref.watch(albumCountProvider);
    final limit = pageSize * _loadedAlbumPages;
    // Watch downloaded content IDs so filter updates reactively.
    if (_downloadedOnly) {
      ref.watch(downloadedContentIdsProvider);
    }
    final sortOrder = _toAlbumSortOrder(_albumSort);
    final albumsAsync = ref.watch(
      _downloadedOnly || _albumsLikedOnly || _albumsQuery.isNotEmpty
          ? sortedAlbumsProvider((sort: sortOrder, likedOnly: _albumsLikedOnly))
          : pagedAlbumsProvider((sort: sortOrder, limit: limit)),
    );

    // Preserve previous album data while loading a new page to avoid
    // destroying the scroll position (provider key change → AsyncLoading).
    final items = albumsAsync.asData?.value ?? _cachedAlbums;
    if (albumsAsync.asData != null) {
      _cachedAlbums = albumsAsync.asData!.value;
    }

    if (items == null) {
      // First load — no cached data yet.
      return NavisRefreshIndicator(
        onRefresh: _refreshLibrary,
        child: albumsAsync.when(
          data: (_) => const SizedBox.shrink(), // handled above
          loading: () => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const <Widget>[
              _LoadingListPlaceholder(),
              _LoadingListPlaceholder(),
              _LoadingListPlaceholder(),
            ],
          ),
          error: (error, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: <Widget>[
              ErrorState(
                title: l10n.libraryAlbumsErrorTitle,
                onRetry: _refreshLibrary,
                retryLabel: l10n.commonRetry,
              ),
            ],
          ),
        ),
      );
    }

    return NavisRefreshIndicator(
      onRefresh: _refreshLibrary,
      child: Builder(
        builder: (context) {
          // Apply "Downloaded Only" filter if active.
          final filteredItems = _downloadedOnly
              ? _filterDownloadedAlbums(items)
              : items;
          // Apply type-to-filter query (client-side substring match).
          final typeFiltered = _albumsQuery.isEmpty
              ? filteredItems
              : filteredItems
                    .where((album) {
                      final q = normalizeSearchText(_albumsQuery);
                      return searchTextMatches(q, [
                        album.name,
                        album.artistName,
                      ]);
                    })
                    .toList(growable: false);
          _reportVisibleAlbumPriority(typeFiltered);
          if (!albumsAsync.isLoading && !albumsAsync.hasError) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _onAlbumsScroll();
            });
          }
          final totalAlbums =
              _downloadedOnly || _albumsLikedOnly || _albumsQuery.isNotEmpty
              ? typeFiltered.length
              : (totalAlbumsAsync.asData?.value ?? items.length);
          final hasMore =
              !_downloadedOnly &&
              !_albumsLikedOnly &&
              _albumsQuery.isEmpty &&
              items.length < totalAlbums;
          return LayoutBuilder(
            builder: (context, constraints) {
              final table = listMode && desktopMode;
              final columns = libraryListColumns(constraints.maxWidth);
              final inset = ContentLayout.padding(constraints.maxWidth);
              final tableColumns = albumTableColumns(
                l10n,
                sorted: switch (_albumSort) {
                  _AlbumSort.name => 'title',
                  _AlbumSort.artist => 'artist',
                  _AlbumSort.newest => 'year',
                  _ => null,
                },
                onSort: _sortAlbumTableBy,
              );
              final scroll = Scrollbar(
                controller: _albumsScrollController,
                thumbVisibility: false,
                interactive: true,
                child: DockInsetBuilder(
                  builder: (context, dockInset) => CustomScrollView(
                    // The page storage key restores the offset when a layout
                    // class change (fold, rotation) rebuilds this subtree.
                    key: const PageStorageKey<String>('library-albums'),
                    controller: _albumsScrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: <Widget>[
                      if (typeFiltered.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.only(bottom: dockInset),
                            child: EmptyState(
                              title: _albumsQuery.isNotEmpty
                                  ? l10n.libraryFilterNoResults(_albumsQuery)
                                  : _albumsLikedOnly
                                  ? l10n.libraryLikedOnlyEmptyTitle
                                  : _downloadedOnly
                                  ? l10n.libraryDownloadedOnlyEmpty
                                  : l10n.libraryAlbumsEmptyTitle,
                              subtitle: _albumsQuery.isNotEmpty
                                  ? null
                                  : _albumsLikedOnly
                                  ? l10n.libraryLikedOnlyEmptySubtitle
                                  : _downloadedOnly
                                  ? l10n.libraryDownloadedOnlyEmptySubtitle
                                  : l10n.libraryAlbumsEmptySubtitle,
                              icon: _albumsQuery.isNotEmpty
                                  ? Icons.search_off
                                  : _albumsLikedOnly
                                  ? Icons.favorite_border_outlined
                                  : _downloadedOnly
                                  ? Icons.download_done_outlined
                                  : Icons.album_outlined,
                              action: _buildClearFiltersAction(
                                includesAlbumsLiked: true,
                                includesAlbumsText: true,
                              ),
                            ),
                          ),
                        )
                      else if (listMode)
                        _albumListSliver(
                          typeFiltered,
                          columns: columns,
                          table: table,
                          tableColumns: tableColumns,
                          padding: EdgeInsets.symmetric(horizontal: inset),
                        )
                      else
                        ResponsiveContentSliverGrid(
                          anchor: _albumsGridAnchor,
                          itemCount: typeFiltered.length,
                          itemBuilder: (context, index) {
                            final album = typeFiltered[index];
                            return RepaintBoundary(
                              child: AlbumCard(
                                key: ValueKey(album.id),
                                album: album,
                                size: AlbumCardSize.library,
                                badge: AlbumDownloadBadge(albumId: album.id),
                                onTap: () {
                                  ref
                                      .read(
                                        librarySyncControllerProvider.notifier,
                                      )
                                      .registerAlbumInteraction(album.id);
                                  NavService.openAlbumDetail(
                                    context,
                                    ref,
                                    album.id,
                                  );
                                },
                                onLongPress: () => showAlbumContextMenu(
                                  context,
                                  ref,
                                  album.id,
                                ),
                                onSecondaryTapDown: (details) =>
                                    showAlbumContextMenu(
                                      context,
                                      ref,
                                      album.id,
                                      anchor: details.globalPosition,
                                    ),
                              ),
                            );
                          },
                        ),
                      if (hasMore)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                            child: Text(
                              l10n.libraryAlbumsPagingProgress(
                                items.length,
                                totalAlbums,
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      if (typeFiltered.isNotEmpty)
                        SliverToBoxAdapter(child: SizedBox(height: dockInset)),
                    ],
                  ),
                ),
              );
              if (!table || typeFiltered.isEmpty) return scroll;
              return Column(
                children: <Widget>[
                  LibraryTableHeader(
                    columns: tableColumns,
                    actionsWidth: kLibraryTableAlbumActions,
                    padding: EdgeInsets.symmetric(horizontal: inset),
                  ),
                  Expanded(child: scroll),
                ],
              );
            },
          );
        },
      ),
    );
  }

  // ponytail: headers sort only through the existing AlbumSortOrder (Title ->
  // name, Artist -> artist, Year -> newest); Songs and Duration have no order
  // and there is no asc/desc toggle. Add both with a DAO direction.
  void _sortAlbumTableBy(String column) => _setAlbumSort(switch (column) {
    'title' => _AlbumSort.name,
    'artist' => _AlbumSort.artist,
    _ => _AlbumSort.newest,
  });

  void _openAlbum(BuildContext context, String albumId) {
    ref
        .read(librarySyncControllerProvider.notifier)
        .registerAlbumInteraction(albumId);
    NavService.openAlbumDetail(context, ref, albumId);
  }

  /// The Albums list: one table row per album on desktop, else rows in
  /// [columns] columns. Built lazily, so a 6k album library stays cheap.
  Widget _albumListSliver(
    List<AlbumsTableData> albums, {
    required int columns,
    required bool table,
    required List<LibraryTableColumn> tableColumns,
    required EdgeInsetsGeometry padding,
  }) {
    final perRow = table ? 1 : columns;
    return SliverList.builder(
      itemCount: (albums.length + perRow - 1) ~/ perRow,
      itemBuilder: (context, row) {
        final rowAlbums = albums.skip(row * perRow).take(perRow);
        return RepaintBoundary(
          child: table
              ? _albumTableRow(context, rowAlbums.first, tableColumns, padding)
              : LibraryListCellRow(
                  columns: columns,
                  cells: <Widget>[
                    for (final album in rowAlbums)
                      _albumListRow(context, album),
                  ],
                ),
        );
      },
    );
  }

  Widget _albumListRow(BuildContext context, AlbumsTableData album) =>
      AlbumListRow(
        key: ValueKey<String>('list-album-${album.id}'),
        album: album,
        onTap: () => _openAlbum(context, album.id),
        onLongPress: () => showAlbumContextMenu(context, ref, album.id),
        onMorePressed: (anchor) =>
            showAlbumContextMenu(context, ref, album.id, anchor: anchor),
        onSecondaryTapDown: (details) => showAlbumContextMenu(
          context,
          ref,
          album.id,
          anchor: details.globalPosition,
        ),
      );

  Widget _albumTableRow(
    BuildContext context,
    AlbumsTableData album,
    List<LibraryTableColumn> columns,
    EdgeInsetsGeometry padding,
  ) => AlbumTableRow(
    key: ValueKey<String>('table-album-${album.id}'),
    album: album,
    columns: columns,
    padding: padding,
    onTap: () => _openAlbum(context, album.id),
    onSecondaryTapDown: (details) => showAlbumContextMenu(
      context,
      ref,
      album.id,
      anchor: details.globalPosition,
    ),
    onPlay: () => unawaited(playAlbumById(ref, album.id)),
    onLikeToggled: () =>
        unawaited(_saveStarred(album.id, 'album', album.starred == null)),
    onMore: (anchor) =>
        showAlbumContextMenu(context, ref, album.id, anchor: anchor),
  );

  Widget _buildAlbumsByYearTab(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (_downloadedOnly) {
      ref.watch(downloadedContentIdsProvider);
    }
    final sectionsAsync = ref.watch(
      albumYearSectionsProvider((
        likedOnly: _albumsLikedOnly,
        downloadedOnly: _downloadedOnly,
      )),
    );
    if (sectionsAsync.asData != null) {
      var sections = sectionsAsync.asData!.value;
      // Apply type-to-filter to the year-based view.
      if (_albumsQuery.isNotEmpty) {
        final q = normalizeSearchText(_albumsQuery);
        sections = sections
            .map(
              (s) => AlbumYearSection(
                title: s.title,
                decadeStart: s.decadeStart,
                year: s.year,
                isUnknownYear: s.isUnknownYear,
                albums: s.albums
                    .where((a) => searchTextMatches(q, [a.name, a.artistName]))
                    .toList(growable: false),
              ),
            )
            .where((s) => s.albums.isNotEmpty)
            .toList(growable: false);
      }
      _ensureYearListCache(sections);
    }

    return Column(
      children: <Widget>[
        Expanded(
          child: NavisRefreshIndicator(
            onRefresh: _refreshLibrary,
            child: _yearListItems.isEmpty && sectionsAsync.asData == null
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const <Widget>[
                      _LoadingListPlaceholder(),
                      _LoadingListPlaceholder(),
                      _LoadingListPlaceholder(),
                    ],
                  )
                : _yearListItems.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: <Widget>[
                      EmptyState(
                        title: _albumsQuery.isNotEmpty
                            ? l10n.libraryFilterNoResults(_albumsQuery)
                            : l10n.libraryAlbumsByYearEmptyTitle,
                        subtitle: _albumsQuery.isNotEmpty
                            ? l10n.libraryFilterNoResultsSubtitle
                            : l10n.libraryAlbumsByYearEmptySubtitle,
                        icon: _albumsQuery.isNotEmpty
                            ? Icons.search_off_rounded
                            : Icons.calendar_today_outlined,
                        action: _buildClearFiltersAction(
                          includesAlbumsLiked: true,
                          includesAlbumsText: true,
                        ),
                      ),
                    ],
                  )
                : Stack(
                    children: <Widget>[
                      DockInsetBuilder(
                        builder: (context, dockInset) =>
                            ScrollablePositionedList.builder(
                              itemCount: _yearListItems.length,
                              initialScrollIndex: _yearFirstIndex.clamp(
                                0,
                                _yearListItems.length - 1,
                              ),
                              itemScrollController: _yearItemScrollController,
                              itemPositionsListener: _yearItemPositionsListener,
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding:
                                  EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    52 + sectionRailEndGap(context),
                                    12,
                                  ) +
                                  EdgeInsets.only(bottom: dockInset),
                              itemBuilder: (context, index) {
                                final item = _yearListItems[index];
                                if (item.isHeader) {
                                  return Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      4,
                                      16,
                                      4,
                                      8,
                                    ),
                                    child: Text(
                                      item.isUnknownYear
                                          ? l10n.libraryUnknownYear
                                          : item.label,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                  );
                                }
                                // Album pair row.
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Expanded(
                                        child: _buildYearAlbumCard(
                                          context,
                                          item.albums[0],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: item.albums.length > 1
                                            ? _buildYearAlbumCard(
                                                context,
                                                item.albums[1],
                                              )
                                            : const SizedBox.shrink(),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                      ),
                      Positioned(
                        right: 0,
                        top: 8,
                        bottom: 8,
                        child: _SectionRail(
                          railKey: const Key('albumYearRail'),
                          width: 52,
                          labels: _yearDecadeStartIndex.keys.toList(
                            growable: false,
                          ),
                          activeLabel: _activeYearDecade,
                          onLabelSelected: _scrollToYearDecade,
                          onInteractionStart: () {
                            if (_isYearRailScrubbing) {
                              return;
                            }
                            setState(() => _isYearRailScrubbing = true);
                          },
                          onInteractionEnd: () {
                            if (!_isYearRailScrubbing) {
                              return;
                            }
                            setState(() => _isYearRailScrubbing = false);
                          },
                        ),
                      ),
                      if (_isYearRailScrubbing && _activeYearDecade != null)
                        _RailOverlay(
                          overlayKey: const Key('albumYearOverlay'),
                          label: _activeYearDecade!,
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildYearAlbumCard(BuildContext context, AlbumsTableData album) {
    return RepaintBoundary(
      child: AlbumCard(
        key: ValueKey('year-album-${album.id}'),
        album: album,
        size: AlbumCardSize.library,
        badge: AlbumDownloadBadge(albumId: album.id),
        onTap: () {
          ref
              .read(librarySyncControllerProvider.notifier)
              .registerAlbumInteraction(album.id);
          NavService.openAlbumDetail(context, ref, album.id);
        },
        onLongPress: () => showAlbumContextMenu(context, ref, album.id),
        onSecondaryTapDown: (details) => showAlbumContextMenu(
          context,
          ref,
          album.id,
          anchor: details.globalPosition,
        ),
      ),
    );
  }

  /// The Liked tab's active filter: the typed query on desktop, else the
  /// touch field.
  String get _likedQuery => activeFilterQuery(_likedFilter.text);

  void _clearLikedFilter() {
    _likedFilter.clear();
    clearTypeFilter();
  }

  Widget _buildLikedTab(BuildContext context, {required bool desktopMode}) {
    final body = _buildLikedBody(context, desktopMode: desktopMode);
    if (!desktopMode) return body;
    final l10n = AppLocalizations.of(context)!;
    return LibraryDesktopPage(
      title: librarySectionLabel(l10n, LibrarySection.liked),
      count: libraryCountLabel(
        l10n.libraryCountLikedSongs,
        ref.watch(librarySectionCountProvider(LibrarySection.liked)),
      ),
      controller: _likedFilter,
      hint: l10n.libraryLikedFilterHint,
      typedQuery: typeFilterQuery,
      onChanged: (_) => setState(() {}),
      onClear: _clearLikedFilter,
      onClearTyped: clearTypeFilter,
      child: body,
    );
  }

  Widget _buildLikedBody(BuildContext context, {required bool desktopMode}) {
    final l10n = AppLocalizations.of(context)!;
    final likedQuery = _likedQuery;
    final normalizedLikedQuery = normalizeSearchText(likedQuery);
    // Filter the full recent order before deriving a pane-sized preview.
    final likedAlbumsRecentAsync = ref.watch(likedAlbumsRecentProvider);

    final likedAlbumSongsAsync = ref.watch(likedAlbumSongsProvider);
    final likedArtistsAsync = ref.watch(likedArtistsProvider);
    final likedSongsAsync = ref.watch(likedSongsProvider);
    final likedPlaybackSongs = ref.watch(likedPlaybackSongsProvider);
    final downloadedContentIds = _downloadedOnly
        ? ref.watch(downloadedContentIdsProvider).asData?.value
        : null;
    final downloadedSongIds = _downloadedOnly
        ? ref.watch(downloadedSongIdsProvider).asData?.value
        : null;

    final isLoading =
        likedAlbumsRecentAsync.isLoading ||
        likedAlbumSongsAsync.isLoading ||
        likedArtistsAsync.isLoading ||
        likedSongsAsync.isLoading;
    final albums = _downloadedOnly
        ? (likedAlbumsRecentAsync.asData?.value ?? const <AlbumsTableData>[])
              .where(
                (album) =>
                    downloadedContentIds?.albumIds.contains(album.id) ?? false,
              )
              .toList(growable: false)
        : likedAlbumsRecentAsync.asData?.value ?? const <AlbumsTableData>[];
    final songs = _filterLikedSongs(
      likedSongsAsync.asData?.value ?? const <SongsTableData>[],
      downloadedSongIds: _downloadedOnly ? downloadedSongIds : null,
    );
    final filteredPlaybackSongs = _filterLikedSongs(
      likedPlaybackSongs,
      downloadedSongIds: _downloadedOnly ? downloadedSongIds : null,
      typeFilterQuery: likedQuery,
    );
    final artists = _downloadedOnly
        ? (likedArtistsAsync.asData?.value ?? const <ArtistsTableData>[])
              .where(
                (artist) =>
                    downloadedContentIds?.artistIds.contains(artist.id) ??
                    false,
              )
              .toList(growable: false)
        : likedArtistsAsync.asData?.value ?? const <ArtistsTableData>[];
    // Apply type-to-filter if active.
    final filteredAlbums = likedQuery.isEmpty
        ? albums
        : albums
              .where(
                (a) => searchTextMatches(normalizedLikedQuery, [
                  a.name,
                  a.artistName,
                ]),
              )
              .toList(growable: false);
    final filteredArtists = likedQuery.isEmpty
        ? artists
        : artists
              .where((a) => searchTextMatches(normalizedLikedQuery, [a.name]))
              .toList(growable: false);
    final filteredSongs = _filterLikedSongs(
      likedSongsAsync.asData?.value ?? const <SongsTableData>[],
      downloadedSongIds: _downloadedOnly ? downloadedSongIds : null,
      typeFilterQuery: likedQuery,
    );
    final showFilterField =
        !desktopMode &&
        (albums.isNotEmpty || artists.isNotEmpty || songs.isNotEmpty);
    // A hidden field must not keep filtering content that appears later.
    if (!desktopMode && !showFilterField && _likedFilter.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _likedFilter.clear();
        setState(() {});
      });
    }
    final error =
        likedAlbumsRecentAsync.error ??
        likedAlbumSongsAsync.error ??
        likedArtistsAsync.error ??
        likedSongsAsync.error;

    if (error != null && albums.isEmpty && artists.isEmpty && songs.isEmpty) {
      return NavisRefreshIndicator(
        onRefresh: _refreshLibrary,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: <Widget>[
            ErrorState(
              title: l10n.libraryAlbumsErrorTitle,
              onRetry: _refreshLibrary,
              retryLabel: l10n.commonRetry,
            ),
          ],
        ),
      );
    }

    if (isLoading && albums.isEmpty && artists.isEmpty && songs.isEmpty) {
      return NavisRefreshIndicator(
        onRefresh: _refreshLibrary,
        child: ListView(
          controller: _likedScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          children: const <Widget>[
            _LoadingListPlaceholder(),
            _LoadingListPlaceholder(),
            _LoadingListPlaceholder(),
          ],
        ),
      );
    }

    // Desktop filters by typing; touch gets the field, pinned above the list.
    final refreshable = NavisRefreshIndicator(
      onRefresh: _refreshLibrary,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final padding = ContentLayout.padding(constraints.maxWidth);
          final width = (constraints.maxWidth - padding * 2).clamp(
            0.0,
            double.infinity,
          );
          final gap = ContentLayout.gap(width);
          final compactTitles = width < kAdaptiveMediumWidth;
          final titleStyle = compactTitles
              ? Theme.of(context).textTheme.titleMedium
              : Theme.of(context).textTheme.titleLarge;
          // Liked sections share one inset; See all buttons carry their own
          // padding, so the end inset is smaller.
          const sectionHeaderPadding = EdgeInsetsDirectional.fromSTEB(
            16,
            8,
            8,
            4,
          );
          final albumExtent = width < kAdaptiveMediumWidth ? 128.0 : 148.0;
          final artistExtent = width < kAdaptiveMediumWidth ? 56.0 : 64.0;
          final artistWidth = width < kAdaptiveMediumWidth ? 80.0 : 88.0;
          final artistPreview = filteredArtists
              .take(ContentLayout.shelfLimit(width, artistWidth))
              .toList(growable: false);
          final albumPreview = filteredAlbums
              .take(ContentLayout.shelfLimit(width, albumExtent))
              .toList(growable: false);
          return DockInsetBuilder(
            builder: (context, dockInset) => CustomScrollView(
              key: const PageStorageKey<String>('library-liked'),
              controller: _likedScrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: <Widget>[
                if (filteredAlbums.isEmpty &&
                    filteredArtists.isEmpty &&
                    filteredSongs.isEmpty &&
                    filteredPlaybackSongs.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: dockInset),
                      child: likedQuery.isNotEmpty
                          ? FilterNoResults(
                              query: likedQuery,
                              onClear: _clearLikedFilter,
                            )
                          : EmptyState(
                              title: _downloadedOnly
                                  ? l10n.libraryDownloadedOnlyEmpty
                                  : l10n.libraryLikedEmptyTitle,
                              subtitle: _downloadedOnly
                                  ? l10n.libraryDownloadedOnlyEmptySubtitle
                                  : l10n.libraryLikedEmptySubtitle,
                              icon: _downloadedOnly
                                  ? Icons.download_done_outlined
                                  : Icons.favorite_border_outlined,
                              action: _buildClearFiltersAction(),
                            ),
                    ),
                  )
                else ...<Widget>[
                  if (filteredArtists.isNotEmpty)
                    SliverToBoxAdapter(
                      child: NavisSectionHeader(
                        title: l10n.libraryLikedArtistsSectionTitle,
                        compact: compactTitles,
                        padding: sectionHeaderPadding,
                        onSeeAll: _openLikedArtistsAll,
                      ),
                    ),
                  if (filteredArtists.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: padding),
                        child: ContentShelf(
                          key: const ValueKey('liked-artists-shelf'),
                          extent: artistWidth,
                          height:
                              artistTileHeight(context, artistWidth) -
                              artistWidth +
                              artistExtent +
                              8,
                          gap: gap,
                          itemCount: artistPreview.length,
                          itemBuilder: (context, index) {
                            final artist = artistPreview[index];
                            return SizedBox(
                              width: artistWidth,
                              child: _LikedArtistStripTile(
                                artist: artist,
                                artworkExtent: artistExtent,
                                onTap: () => NavService.openArtistDetail(
                                  context,
                                  ref,
                                  artist.id,
                                ),
                                onLongPress: () =>
                                    _showArtistActions(context, artist.id),
                                onSecondaryTapDown: (details) =>
                                    _showArtistActions(
                                      context,
                                      artist.id,
                                      anchor: details.globalPosition,
                                    ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  if (filteredAlbums.isNotEmpty)
                    SliverToBoxAdapter(
                      child: NavisSectionHeader(
                        title: l10n.libraryLikedAlbumsSectionTitle,
                        compact: compactTitles,
                        padding: sectionHeaderPadding,
                        onSeeAll: () =>
                            NavService.openLikedAlbums(context, ref),
                      ),
                    ),
                  if (filteredAlbums.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(padding, 4, padding, 4),
                        child: ContentShelf(
                          key: const ValueKey('liked-albums-shelf'),
                          showNextTooltip: false,
                          extent: albumExtent,
                          height: albumExtent + albumCardExtraHeight(context),
                          gap: gap,
                          itemCount: albumPreview.length,
                          itemBuilder: (context, index) {
                            final album = albumPreview[index];
                            return RepaintBoundary(
                              child: AlbumCard(
                                key: ValueKey('liked-album-${album.id}'),
                                album: album,
                                size: AlbumCardSize.compact,
                                extent: albumExtent,
                                badge: AlbumDownloadBadge(albumId: album.id),
                                onTap: () {
                                  ref
                                      .read(
                                        librarySyncControllerProvider.notifier,
                                      )
                                      .registerAlbumInteraction(album.id);
                                  NavService.openAlbumDetail(
                                    context,
                                    ref,
                                    album.id,
                                  );
                                },
                                onLongPress: () => showAlbumContextMenu(
                                  context,
                                  ref,
                                  album.id,
                                ),
                                onSecondaryTapDown: (details) =>
                                    showAlbumContextMenu(
                                      context,
                                      ref,
                                      album.id,
                                      anchor: details.globalPosition,
                                    ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  if (filteredSongs.isNotEmpty ||
                      filteredPlaybackSongs.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          16,
                          12,
                          16,
                          8,
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                l10n.libraryLikedSongsSectionTitle,
                                style: titleStyle,
                              ),
                            ),
                            if (filteredPlaybackSongs.isNotEmpty)
                              EntityActionBar(
                                compact: width < kAdaptiveMediumWidth,
                                onPlay: () => unawaited(
                                  _queueLikedSongs(filteredPlaybackSongs),
                                ),
                                onShuffle: () => unawaited(
                                  _queueLikedSongs(
                                    filteredPlaybackSongs,
                                    shuffle: true,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (filteredSongs.isNotEmpty)
                    SliverToBoxAdapter(
                      child: AdaptiveTrackHeader(
                        actionExtent: desktopMode ? null : 96,
                      ),
                    ),
                  if (filteredSongs.isNotEmpty)
                    SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final song = filteredSongs[index];
                        return Builder(
                          builder: (rowContext) => TrackListTile(
                            song: song,
                            actionExtent: desktopMode ? null : 96,
                            downloadStatus: desktopMode
                                ? null
                                : SongDownloadStatusGlyph(songId: song.id),
                            trailing: desktopMode
                                ? DesktopSongActions(
                                    song: song,
                                    keyPrefix: 'liked-song',
                                  )
                                : Builder(
                                    builder: (buttonContext) => IconButton(
                                      tooltip: MaterialLocalizations.of(context)
                                          .showMenuTooltip,
                                      icon: const Icon(Icons.more_vert),
                                      onPressed: () => showSongContextMenu(
                                        this.context,
                                        ref,
                                        song,
                                        anchorContext: buttonContext,
                                      ),
                                    ),
                                  ),
                            onTap: () {
                              _handleLikedSongTap(
                                song,
                                playbackSongs: filteredPlaybackSongs,
                              );
                            },
                            onLongPress: () => showSongContextMenu(
                              this.context,
                              ref,
                              song,
                              anchorContext: rowContext,
                            ),
                          ),
                        );
                      }, childCount: filteredSongs.length),
                    ),
                ],
                if (filteredAlbums.isNotEmpty ||
                    filteredArtists.isNotEmpty ||
                    filteredSongs.isNotEmpty ||
                    filteredPlaybackSongs.isNotEmpty)
                  SliverToBoxAdapter(child: SizedBox(height: dockInset)),
              ],
            ),
          );
        },
      ),
    );
    if (!showFilterField) return refreshable;
    return Column(
      children: <Widget>[
        LibraryToolbar(
          // Liked rows sit on a fixed 16 inset at every width.
          inset: 16,
          count: libraryCountLabel(
            l10n.libraryCountLikedSongs,
            ref.watch(librarySectionCountProvider(LibrarySection.liked)),
          ),
          controller: _likedFilter,
          hint: l10n.libraryLikedFilterHint,
          onChanged: (_) => setState(() {}),
          onClear: _clearLikedFilter,
          filters: _activeFilters(l10n, downloaded: _downloadedOnly),
        ),
        Expanded(child: refreshable),
      ],
    );
  }

  void _handleLikedSongTap(
    SongsTableData song, {
    required List<SongsTableData> playbackSongs,
  }) {
    if (shouldQueueLikedPlayback(
      albumQueueEnabled: ref.read(albumQueueEnabledProvider),
      likedQueueEnabled: ref.read(likedQueueEnabledProvider),
      eligibleSongCount: playbackSongs.length,
    )) {
      final startIndex = playbackSongs.indexWhere(
        (candidate) => candidate.id == song.id,
      );
      ref
          .read(queueProvider.notifier)
          .replaceWithTableData(
            playbackSongs,
            startIndex: startIndex < 0 ? 0 : startIndex,
            autoPlay: true,
          )
          .ignore();
      return;
    }

    ref.read(queueProvider.notifier).replaceWithTableData(<SongsTableData>[
      song,
    ], autoPlay: true).ignore();
  }

  /// "See all" opens the liked artists page, like liked albums does.
  void _openLikedArtistsAll() {
    NavService.openLikedArtists(context, ref);
  }

  Future<void> _queueLikedSongs(
    List<SongsTableData> songs, {
    bool shuffle = false,
  }) async {
    if (songs.isEmpty) {
      return;
    }
    final songsToQueue = List<SongsTableData>.of(songs);
    if (shuffle) {
      songsToQueue.shuffle();
    }
    try {
      await ref
          .read(queueProvider.notifier)
          .replaceWithTableData(
            songsToQueue,
            autoPlay: true,
            originalOrder: shuffle
                ? songs.map((song) => song.id).toList()
                : null,
          );
    } on Object {
      if (!mounted) {
        return;
      }
      final l10n = AppLocalizations.of(context)!;
      showAppNotice(
        context,
        message: l10n.playbackActionFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  void _onAlbumsScroll() {
    if (_albumSort == _AlbumSort.byYear ||
        _downloadedOnly ||
        _albumsLikedOnly ||
        _albumsQuery.isNotEmpty ||
        !_albumsScrollController.hasClients) {
      return;
    }
    final metrics = _albumsScrollController.position;
    if (!metrics.hasContentDimensions ||
        metrics.extentAfter >= metrics.viewportDimension) {
      return;
    }
    final sort = _toAlbumSortOrder(_albumSort);
    final pageSize = ref.read(albumPageSizeProvider);
    final current = ref.read(
      pagedAlbumsProvider((sort: sort, limit: pageSize * _loadedAlbumPages)),
    );
    final items = current.asData?.value;
    final total = ref.read(albumCountProvider).asData?.value;
    // A partial or failed response must not spin through additional page keys.
    if (current.isLoading ||
        current.hasError ||
        items == null ||
        total == null ||
        items.length < pageSize * _loadedAlbumPages ||
        items.length >= total) {
      return;
    }
    setState(() => _loadedAlbumPages += 1);
  }

  void _reportVisibleAlbumPriority(List<AlbumsTableData> albums) {
    if (_albumSort == _AlbumSort.byYear) {
      return;
    }
    if (albums.isEmpty) {
      return;
    }
    final ids = albums
        .take(24)
        .map((album) => album.id)
        .where((id) => id.trim().isNotEmpty)
        .toList(growable: false);
    if (ids.isEmpty) {
      return;
    }
    final signature = ids.join('|');
    if (signature == _lastVisibleAlbumSignature) {
      return;
    }
    _lastVisibleAlbumSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ref.read(librarySyncControllerProvider.notifier).setVisibleAlbumIds(ids);
    });
  }

  AlbumSortOrder _toAlbumSortOrder(_AlbumSort sort) {
    return switch (sort) {
      _AlbumSort.recentlyAdded => AlbumSortOrder.recentlyAdded,
      _AlbumSort.newest => AlbumSortOrder.newest,
      _AlbumSort.name => AlbumSortOrder.name,
      _AlbumSort.artist => AlbumSortOrder.artist,
      _AlbumSort.byYear => AlbumSortOrder.newest,
    };
  }

  List<AlbumsTableData> _filterDownloadedAlbums(List<AlbumsTableData> albums) {
    final contentIds = ref.read(downloadedContentIdsProvider).asData?.value;
    if (contentIds == null) return const [];
    return albums
        .where((album) => contentIds.albumIds.contains(album.id))
        .toList();
  }

  List<ArtistsTableData> _filterDownloadedArtists(
    List<ArtistsTableData> artists,
  ) {
    final contentIds = ref.read(downloadedContentIdsProvider).asData?.value;
    if (contentIds == null) return const [];
    return artists
        .where((artist) => contentIds.artistIds.contains(artist.id))
        .toList();
  }

  Map<String, List<ArtistsTableData>> _groupArtistsByInitial(
    List<ArtistsTableData> artists,
  ) {
    final grouped = <String, List<ArtistsTableData>>{};
    for (final artist in artists) {
      final first = artist.name.isEmpty ? '#' : artist.name.substring(0, 1);
      final initial = RegExp('[A-Za-z]').hasMatch(first.toUpperCase())
          ? first.toUpperCase()
          : '#';
      grouped.putIfAbsent(initial, () => <ArtistsTableData>[]).add(artist);
    }
    for (final entry in grouped.entries) {
      entry.value.sort((a, b) => a.name.compareTo(b.name));
    }
    return grouped;
  }

  List<_ArtistListItem> _buildArtistListItems(
    Map<String, List<ArtistsTableData>> grouped,
    List<String> letters,
    int columns,
  ) {
    final items = <_ArtistListItem>[];
    for (final letter in letters) {
      items.add(_ArtistListItem.header(letter));
      final byLetter = grouped[letter] ?? const <ArtistsTableData>[];
      for (var i = 0; i < byLetter.length; i += columns) {
        items.add(
          _ArtistListItem.artist(
            letter,
            byLetter[i],
            columns > 1 && i + 1 < byLetter.length ? byLetter[i + 1] : null,
          ),
        );
      }
    }
    return items;
  }

  Map<String, int> _buildArtistLetterStartIndex(List<_ArtistListItem> items) {
    final indexByLetter = <String, int>{};
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.artist == null) {
        indexByLetter[item.letter] ??= i;
      }
    }
    return indexByLetter;
  }

  Widget _buildArtistsGrid(
    BuildContext context,
    List<ArtistsTableData> artists,
  ) {
    final grouped = _groupArtistsByInitial(artists);
    final letters = grouped.keys.toList(growable: false)..sort();
    _artistGridSectionKeys = <String, GlobalKey>{
      for (final letter in letters)
        letter: _artistGridSectionKeys[letter] ?? GlobalKey(),
    };

    _artistsGridAnchor
      ..paused = _isArtistRailScrubbing
      ..releaseWhere((letter) => !grouped.containsKey(letter));

    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = ContentLayout.padding(constraints.maxWidth);
        // A layout change (fold, column count) moves the sections without a
        // scroll, so the active letter is recomputed on metrics changes too.
        return NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _onArtistsGridScrolled();
            return false;
          },
          child: DockInsetBuilder(
            builder: (context, dockInset) => CustomScrollView(
              key: const PageStorageKey<String>('library-artists-grid'),
              controller: _artistsGridScrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: <Widget>[
                for (final letter in letters) ...<Widget>[
                  SliverToBoxAdapter(
                    // The key sits on the box child: a sliver's render object is
                    // not a RenderBox, so the scroll tracking could not measure it.
                    child: Padding(
                      key: _artistGridSectionKeys[letter],
                      padding: EdgeInsets.fromLTRB(inset, 10, inset, 6),
                      child: Text(
                        letter,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  ResponsiveContentSliverGrid(
                    anchor: _artistsGridAnchor,
                    anchorId: letter,
                    itemCount: grouped[letter]?.length ?? 0,
                    artists: true,
                    trailingInset: 28 + sectionRailEndGap(context),
                    itemBuilder: (context, index) {
                      final byLetter =
                          grouped[letter] ?? const <ArtistsTableData>[];
                      final artist = byLetter[index];
                      return RepaintBoundary(
                        child: ArtistCard.grid(
                          key: ValueKey(artist.id),
                          artist: artist,
                          onTap: () => NavService.openArtistDetail(
                            context,
                            ref,
                            artist.id,
                          ),
                          onLongPress: () =>
                              _showArtistActions(context, artist.id),
                          onSecondaryTapDown: (details) => _showArtistActions(
                            context,
                            artist.id,
                            anchor: details.globalPosition,
                          ),
                        ),
                      );
                    },
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 72)),
                SliverToBoxAdapter(child: SizedBox(height: dockInset)),
              ],
            ),
          ),
        );
      },
    );
  }

  void _onArtistsGridScrolled() {
    if (!_artistsGridScrollController.hasClients || _isArtistRailScrubbing) {
      return;
    }
    final entries = _artistGridSectionKeys.entries.toList(growable: false)
      ..sort((a, b) => a.key.compareTo(b.key));
    if (entries.isEmpty) {
      return;
    }

    final viewport = _artistsGridScrollController
        .position
        .context
        .notificationContext
        ?.findRenderObject();
    String? nextActive;
    for (final entry in entries) {
      final context = entry.value.currentContext;
      if (context == null) {
        continue;
      }
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) {
        continue;
      }
      // Measured from the grid's own top: it sits at a different screen
      // height on every layout.
      final dy = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (dy <= _kArtistGridActiveLetterOffset) {
        nextActive = entry.key;
      }
    }
    nextActive ??= entries.first.key;

    if (nextActive != _activeArtistLetter && mounted) {
      setState(() => _activeArtistLetter = nextActive);
    }
  }

  void _ensureArtistListCache(
    List<ArtistsTableData> artists, {
    required int columns,
  }) {
    if (identical(_cachedArtists, artists) &&
        _artistListItems.isNotEmpty &&
        columns == _artistListColumns) {
      return;
    }
    // A new column count renumbers the items: keep the one shown first.
    final firstShown =
        columns != _artistListColumns && _artistListItems.isNotEmpty
        ? _artistListItems[_artistsFirstIndex.clamp(
            0,
            _artistListItems.length - 1,
          )]
        : null;
    final grouped = _groupArtistsByInitial(artists);
    final letters = grouped.keys.toList(growable: false)..sort();
    _artistListItems = _buildArtistListItems(grouped, letters, columns);
    _artistListColumns = columns;
    if (firstShown != null) {
      final id = firstShown.artist?.id;
      final index = _artistListItems.indexWhere(
        (item) => id == null
            ? item.artist == null && item.letter == firstShown.letter
            : item.artist?.id == id || item.second?.id == id,
      );
      _artistsFirstIndex = index < 0 ? 0 : index;
    }
    _artistLetterStartIndex = _buildArtistLetterStartIndex(_artistListItems);
    if (_artistLetterStartIndex.isEmpty) {
      _activeArtistLetter = null;
    } else if (_activeArtistLetter == null ||
        !_artistLetterStartIndex.containsKey(_activeArtistLetter)) {
      _activeArtistLetter = _artistLetterStartIndex.keys.first;
    }
    _cachedArtists = artists;
  }

  void _onArtistsViewportChanged() {
    if (_artistListItems.isEmpty) {
      return;
    }
    final positions = _artistsItemPositionsListener.itemPositions.value;
    if (positions.isEmpty) {
      return;
    }
    final visible = positions
        .where(
          (position) =>
              position.itemTrailingEdge > 0 && position.itemLeadingEdge < 1,
        )
        .toList(growable: false);
    if (visible.isEmpty) {
      return;
    }
    final candidates = visible
        .where((position) => position.itemLeadingEdge >= 0)
        .toList(growable: false);
    final targetSet = candidates.isEmpty ? visible : candidates;
    targetSet.sort((a, b) {
      final byEdge = a.itemLeadingEdge.compareTo(b.itemLeadingEdge);
      if (byEdge != 0) {
        return byEdge;
      }
      return a.index.compareTo(b.index);
    });
    final topIndex = targetSet.first.index.clamp(
      0,
      _artistListItems.length - 1,
    );
    // Tracked while scrubbing too: a rail jump must survive a fold.
    _artistsFirstIndex = topIndex;
    final topLetter = _artistListItems[topIndex].letter;
    if (_isArtistRailScrubbing ||
        topLetter == _activeArtistLetter ||
        !mounted) {
      return;
    }
    setState(() => _activeArtistLetter = topLetter);
  }

  void _ensureYearListCache(List<AlbumYearSection> sections) {
    if (identical(_cachedYearSectionsSource, sections) &&
        _yearListItems.isNotEmpty) {
      return;
    }
    _cachedYearSectionsSource = sections;
    final items = <_YearListItem>[];
    final decadeIndex = <String, int>{};
    for (final section in sections) {
      final headerIndex = items.length;
      items.add(
        _YearListItem.header(
          label: section.title,
          isUnknownYear: section.isUnknownYear,
          decadeStart: section.decadeStart,
        ),
      );
      if (section.decadeStart != null) {
        final key = '${section.decadeStart}s';
        decadeIndex.putIfAbsent(key, () => headerIndex);
      }
      for (var i = 0; i < section.albums.length; i += 2) {
        final left = section.albums[i];
        final right = (i + 1 < section.albums.length)
            ? section.albums[i + 1]
            : null;
        items.add(_YearListItem.albumRow(left, right));
      }
    }
    _yearListItems = items;
    _yearDecadeStartIndex = decadeIndex;
    if (_yearDecadeStartIndex.isEmpty) {
      _activeYearDecade = null;
    } else if (_activeYearDecade == null ||
        !_yearDecadeStartIndex.containsKey(_activeYearDecade)) {
      _activeYearDecade = _yearDecadeStartIndex.keys.first;
    }
  }

  void _onYearViewportChanged() {
    if (_yearListItems.isEmpty) {
      return;
    }
    final positions = _yearItemPositionsListener.itemPositions.value;
    if (positions.isEmpty) {
      return;
    }
    final visible = positions
        .where(
          (position) =>
              position.itemTrailingEdge > 0 && position.itemLeadingEdge < 1,
        )
        .toList(growable: false);
    if (visible.isEmpty) {
      return;
    }
    final candidates = visible
        .where((position) => position.itemLeadingEdge >= 0)
        .toList(growable: false);
    final targetSet = candidates.isEmpty ? visible : candidates;
    targetSet.sort((a, b) {
      final byEdge = a.itemLeadingEdge.compareTo(b.itemLeadingEdge);
      if (byEdge != 0) {
        return byEdge;
      }
      return a.index.compareTo(b.index);
    });
    final topIndex = targetSet.first.index.clamp(0, _yearListItems.length - 1);
    _yearFirstIndex = topIndex;
    if (_isYearRailScrubbing) {
      return;
    }
    // Walk back through the flat list to find the nearest section header.
    String? label;
    for (var i = topIndex; i >= 0; i--) {
      final item = _yearListItems[i];
      if (item.isHeader && item.decadeStart != null) {
        label = '${item.decadeStart}s';
        break;
      }
    }
    if (label == null || label == _activeYearDecade || !mounted) {
      return;
    }
    setState(() => _activeYearDecade = label);
  }

  void _scrollToArtistLetter(String letter, {required bool animate}) {
    if (_activeArtistLetter == letter) {
      return;
    }
    if (mounted) {
      setState(() => _activeArtistLetter = letter);
    }
    final isGridMode = ref.read(artistViewModeProvider) == 'grid';
    if (isGridMode) {
      final targetContext = _artistGridSectionKeys[letter]?.currentContext;
      if (targetContext == null) {
        return;
      }

      Scrollable.ensureVisible(
        targetContext,
        duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
        curve: Curves.easeOut,
        alignment: 0,
      );
      return;
    }

    final sectionIndex = _artistLetterStartIndex[letter];
    if (sectionIndex == null || !_artistsItemScrollController.isAttached) {
      return;
    }
    if (animate) {
      unawaited(
        _artistsItemScrollController.scrollTo(
          index: sectionIndex,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        ),
      );
      return;
    }
    _artistsItemScrollController.jumpTo(index: sectionIndex);
  }

  void _scrollToYearDecade(String label, {required bool animate}) {
    if (_activeYearDecade != label) {
      setState(() => _activeYearDecade = label);
    }
    final sectionIndex = _yearDecadeStartIndex[label];
    if (sectionIndex == null || !_yearItemScrollController.isAttached) {
      return;
    }
    if (animate) {
      unawaited(
        _yearItemScrollController.scrollTo(
          index: sectionIndex,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        ),
      );
      return;
    }
    _yearItemScrollController.jumpTo(index: sectionIndex);
  }

  Future<void> _toggleArtistStar(ArtistsTableData artist) =>
      _saveStarred(artist.id, 'artist', artist.starred == null);

  Future<void> _saveStarred(String id, String type, bool liked) async {
    try {
      await ref
          .read(navisDatabaseProvider)
          .starSyncDao
          .setStarred(itemId: id, itemType: type, liked: liked);
    } on Object {
      if (!mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.albumDetailStarFailure,
        level: AppNoticeLevel.error,
      );
    }
  }

  void _showArtistActions(
    BuildContext context,
    String artistId, {
    Offset? anchor,
  }) {
    unawaited(showArtistContextMenu(context, ref, artistId, anchor: anchor));
  }
}
