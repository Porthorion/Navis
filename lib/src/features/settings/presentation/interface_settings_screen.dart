import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';
import 'dart:convert';

import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

class InterfaceSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, super.key});

  /// The row to scroll to and highlight, from a search result; the Library
  /// pages group also tints its Genres row (the link from a genre chip while
  /// the page is hidden).
  final SettingsSearchItem? focus;

  @override
  ConsumerState<InterfaceSettingsScreen> createState() =>
      _InterfaceSettingsScreenState();
}

class _InterfaceSettingsScreenState
    extends ConsumerState<InterfaceSettingsScreen> {
  Timer? _highlightTimer;
  bool _highlightGenres = false;

  @override
  void initState() {
    super.initState();
    if (widget.focus == SettingsSearchItem.libraryPages) {
      _highlightGenres = true;
      _highlightTimer = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _highlightGenres = false);
      });
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final appLocale = ref.watch(appLocaleProvider);
    final languageControlVisible = bool.fromEnvironment(
      'NAVIS_SHOW_LANGUAGE_SETTINGS',
    );
    final languageControlEnabled = AppLocalizations.supportedLocales.length > 1;
    final persistedOrder = ref.watch(homeSectionOrderProvider);
    final sanitizedOrder = HomeSectionIds.resolveOrder(persistedOrder);
    final sanitizedHidden = HomeSectionIds.resolveHidden(
      ref.watch(homeSectionsHiddenProvider),
      persistedOrder: persistedOrder,
    );
    final libraryPageOrder = ref.watch(libraryPageOrderProvider);
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final isDesktop = adaptiveContext.useDesktopShell;
    // Quick Actions are now always-visible below the home logo; remove from
    // the section reorder list on all platforms.
    final displayOrder = sanitizedOrder
        .where((id) => id != HomeSectionIds.quickActions)
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !isDesktop && !settingsInPane(context),
        leading: isDesktop && !settingsInPane(context)
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Text(l10n.settingsInterfaceTitle),
      ),
      body: SettingsFocusScope(
        focus: widget.focus,
        child: AppearanceVisitScope(
          child: SettingsPageWidth(
            child: DockInsetBuilder(
              builder: (context, dockInset) => ListView(
                // A deep link to the Library pages section needs it built to
                // scroll to. The extent is finite: an infinite one breaks the
                // semantics tree.
                scrollCacheExtent: widget.focus != null
                    ? const ScrollCacheExtent.pixels(20000)
                    : null,
                padding: EdgeInsets.only(
                  top: isDesktop ? 24 : 8,
                  bottom: (isDesktop ? 24 : 8) + dockInset,
                ),
                children: <Widget>[
                  AppearanceHeading(
                    title: l10n.interfaceSongTitlesHeading,
                    level: AppearanceHeadingLevel.section,
                  ),
                  SettingsSearchTarget(
                    item: SettingsSearchItem.keepVersions,
                    child: NavisSwitchListTile(
                      contentPadding: appearanceSwitchPadding(context),
                      title: Text(l10n.appearanceKeepTitleVersionLabel),
                      subtitle: Text(l10n.appearanceKeepTitleVersionSub),
                      value: ref.watch(keepTitleVersionVisibleProvider),
                      onChanged: (enabled) async {
                        final db = ref.read(navisDatabaseProvider);
                        await db.appSettingsDao.updateKeepTitleVersionVisible(
                          enabled: enabled,
                        );
                      },
                    ),
                  ),
                  AppearanceHeading(
                    title: l10n.appearanceHomeSectionsLabel,
                    level: AppearanceHeadingLevel.section,
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (!resolveAdaptiveContextFor(context).desktopRuntime)
                        NavisSwitchListTile(
                          title: Text(
                            l10n.appearanceRecommendationsAutoAdvance,
                          ),
                          subtitle: Text(
                            l10n.appearanceRecommendationsAutoAdvanceSub,
                          ),
                          value: ref.watch(
                            homeRecommendationsAutoAdvanceProvider,
                          ),
                          onChanged: (value) async {
                            await ref
                                .read(navisDatabaseProvider)
                                .appSettingsDao
                                .updateHomeRecommendationsAutoAdvance(
                                  enabled: value,
                                );
                          },
                        ),
                      if (!resolveAdaptiveContextFor(context).desktopRuntime &&
                          ref.watch(homeRecommendationsAutoAdvanceProvider))
                        AppearanceChoiceSection(
                          title: l10n.appearanceRecommendationsInterval,
                          selector: SegmentedButton<int>(
                            key: const ValueKey<String>(
                              'recommendationsIntervalSelector',
                            ),
                            showSelectedIcon: false,
                            expandedInsets: EdgeInsets.zero,
                            segments: <ButtonSegment<int>>[
                              for (final seconds
                                  in recommendationIntervalChoices)
                                ButtonSegment<int>(
                                  value: seconds,
                                  label: Text(
                                    l10n.appearanceRecommendationsIntervalSeconds(
                                      seconds,
                                    ),
                                    maxLines: 1,
                                  ),
                                ),
                            ],
                            selected: <int>{
                              ref.watch(homeRecommendationsIntervalProvider),
                            },
                            onSelectionChanged: (selection) => ref
                                .read(navisDatabaseProvider)
                                .appSettingsDao
                                .updateHomeRecommendationsIntervalSeconds(
                                  selection.first,
                                ),
                          ),
                        ),
                      _HomeSectionReorder(
                        order: displayOrder,
                        hidden: sanitizedHidden,
                        hiddenPages: <LibrarySection>{
                          if (!ref.watch(showArtistsPageProvider))
                            LibrarySection.artists,
                          if (!ref.watch(showGenresPageProvider))
                            LibrarySection.genres,
                          if (!ref.watch(showRadioPageProvider))
                            LibrarySection.radio,
                        },
                        onTurnOnPage: (page) async {
                          final dao = ref
                              .read(navisDatabaseProvider)
                              .appSettingsDao;
                          switch (page) {
                            case LibrarySection.genres:
                              await dao.updateShowGenresPage(enabled: true);
                            case LibrarySection.radio:
                              await dao.updateShowRadioPage(enabled: true);
                            case LibrarySection.artists ||
                                LibrarySection.albums ||
                                LibrarySection.liked ||
                                LibrarySection.playlists:
                              await dao.updateShowArtistsPage(enabled: true);
                          }
                        },
                        onReorder: (newOrder) async {
                          final db = ref.read(navisDatabaseProvider);
                          await db.appSettingsDao.updateHomeSectionOrder(
                            jsonEncode(newOrder),
                          );
                        },
                        onToggleVisibility:
                            (sectionId, {required visible}) async {
                              final db = ref.read(navisDatabaseProvider);
                              final current = List<String>.from(
                                sanitizedHidden,
                              );
                              if (visible) {
                                current.remove(sectionId);
                              } else {
                                if (!current.contains(sectionId)) {
                                  current.add(sectionId);
                                }
                              }
                              // [] is "hide nothing"; null would bring the
                              // built-in hidden sections back.
                              await db.appSettingsDao.updateHomeSectionsHidden(
                                jsonEncode(current),
                              );
                              // A hidden-by-default section the user has never
                              // seen resolves hidden again unless the order
                              // marks it as seen (see resolveHidden).
                              if (visible &&
                                  HomeSectionIds.resolveHidden(
                                    current,
                                    persistedOrder: persistedOrder,
                                  ).contains(sectionId)) {
                                await db.appSettingsDao.updateHomeSectionOrder(
                                  jsonEncode(sanitizedOrder),
                                );
                              }
                            },
                      ),
                    ],
                  ),
                  SettingsSearchTarget(
                    item: SettingsSearchItem.libraryPages,
                    child: AppearanceHeading(
                      title: l10n.appearancePagesSectionLabel,
                      level: AppearanceHeadingLevel.section,
                      adornment: Consumer(
                        builder: (context, ref, _) =>
                            AppearanceVisitScope.isTagged(
                              context,
                              ref,
                              SetupHighlight.genresPage,
                            )
                            ? const NewFeatureTag()
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  _LibraryPageReorder(
                    highlighted: _highlightGenres
                        ? LibrarySection.genres
                        : null,
                    order: libraryPageOrder,
                    visibleSections: visibleLibrarySections(
                      orderedSections: libraryPageOrder,
                      showAlbums: ref.watch(showAlbumsPageProvider),
                      showLiked: ref.watch(showLikedPageProvider),
                      showArtists: ref.watch(showArtistsPageProvider),
                      showGenres: ref.watch(showGenresPageProvider),
                      showPlaylists: ref.watch(showPlaylistsPageProvider),
                      showRadio: ref.watch(showRadioPageProvider),
                    ).toSet(),
                    onReorder: (newOrder) async {
                      final db = ref.read(navisDatabaseProvider);
                      await db.appSettingsDao.updateLibraryPageOrder(
                        jsonEncode(
                          newOrder.map((section) => section.name).toList(),
                        ),
                      );
                    },
                    onToggleVisibility: (section, {required visible}) async {
                      final db = ref.read(navisDatabaseProvider);
                      switch (section) {
                        case LibrarySection.albums:
                          await db.appSettingsDao.updateShowAlbumsPage(
                            enabled: visible,
                          );
                        case LibrarySection.liked:
                          await db.appSettingsDao.updateShowLikedPage(
                            enabled: visible,
                          );
                        case LibrarySection.artists:
                          await db.appSettingsDao.updateShowArtistsPage(
                            enabled: visible,
                          );
                        case LibrarySection.genres:
                          await db.appSettingsDao.updateShowGenresPage(
                            enabled: visible,
                          );
                        case LibrarySection.playlists:
                          await db.appSettingsDao.updateShowPlaylistsPage(
                            enabled: visible,
                          );
                        case LibrarySection.radio:
                          await db.appSettingsDao.updateShowRadioPage(
                            enabled: visible,
                          );
                      }
                    },
                  ),
                  if (languageControlVisible) ...[
                    AppearanceHeading(title: l10n.appearanceLanguageLabel),
                    _LanguageSelector(
                      appLocale: appLocale,
                      enabled: languageControlEnabled,
                      onChanged: (localeCode) async {
                        final db = ref.read(navisDatabaseProvider);
                        await db.appSettingsDao.updateAppLocale(localeCode);
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _localeLabel(Locale locale, AppLocalizations l10n) {
  switch (locale.languageCode) {
    case 'en':
      return l10n.appearanceLanguageEnglish;
    default:
      return locale.languageCode;
  }
}

class _LanguageSelector extends StatelessWidget {
  const new({
    required this.appLocale,
    required this.enabled,
    required this.onChanged,
  });

  final String? appLocale;
  final bool enabled;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: appLocale,
        decoration: InputDecoration(
          helperText: enabled ? null : l10n.appearanceLanguageUnavailable,
        ),
        items: <DropdownMenuItem<String?>>[
          DropdownMenuItem<String?>(
            value: null,
            child: Text(l10n.appearanceLanguageSystemDefault),
          ),
          ...AppLocalizations.supportedLocales.map(
            (locale) => DropdownMenuItem<String?>(
              value: locale.languageCode,
              child: Text(_localeLabel(locale, l10n)),
            ),
          ),
        ],
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Home section reorder + visibility toggle
// ---------------------------------------------------------------------------

class _HomeSectionReorder extends StatefulWidget {
  const new({
    required this.order,
    required this.hidden,
    required this.onReorder,
    required this.onToggleVisibility,
    required this.hiddenPages,
    required this.onTurnOnPage,
  });

  final List<String> order;
  final List<String> hidden;

  /// The Library pages that are off; a section that needs one is disabled.
  final Set<LibrarySection> hiddenPages;
  final ValueChanged<LibrarySection> onTurnOnPage;
  final ValueChanged<List<String>> onReorder;
  final void Function(String sectionId, {required bool visible})
  onToggleVisibility;

  @override
  State<_HomeSectionReorder> createState() => _HomeSectionReorderState();
}

class _HomeSectionReorderState extends State<_HomeSectionReorder> {
  late List<String> _localOrder;

  @override
  void initState() {
    super.initState();
    _localOrder = List<String>.from(widget.order);
  }

  @override
  void didUpdateWidget(covariant _HomeSectionReorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order) {
      _localOrder = List<String>.from(widget.order);
    }
  }

  String _sectionLabel(String id, AppLocalizations l10n) {
    switch (id) {
      case HomeSectionIds.recentlyLikedAlbums:
        return l10n.homeSectionRecentlyLikedAlbums;
      case HomeSectionIds.likedTracks:
        return l10n.homeSectionLikedTracks;
      case HomeSectionIds.recentlyAdded:
        return l10n.homeSectionRecentlyAdded;
      case HomeSectionIds.randomAlbumList:
        return l10n.homeSectionRandomAlbumList;
      case HomeSectionIds.recentlyPlayed:
        return l10n.homeSectionRecentlyPlayed;
      case HomeSectionIds.randomAlbums:
        return l10n.homeSectionRandomAlbums;
      case HomeSectionIds.mostPlayed:
        return l10n.homeSectionMostPlayed;
      case HomeSectionIds.recentlyPlayedTracks:
        return l10n.homeSectionRecentlyPlayedTracks;
      case HomeSectionIds.frequentAlbums:
        return l10n.homeSectionFrequentAlbums;
      case HomeSectionIds.newReleases:
        return l10n.homeSectionNewReleases;
      case HomeSectionIds.quickActions:
        return l10n.homeSectionQuickActions;
      case HomeSectionIds.jumpBackIn:
        return l10n.homeSectionJumpBackIn;
      case HomeSectionIds.quickPicks:
        return l10n.homeSectionQuickPicks;
      case HomeSectionIds.yourArtists:
        return l10n.homeSectionYourArtists;
      case HomeSectionIds.browseByGenre:
        return l10n.homeSectionBrowseByGenre;
      case HomeSectionIds.madeForYou:
        return l10n.playlistsSectionMadeForYou;
      case HomeSectionIds.byDecade:
        return l10n.homeSectionByDecade;
      case HomeSectionIds.radio:
        return l10n.homeSectionRadio;
      case HomeSectionIds.onThisDay:
        return l10n.homeSectionOnThisDay;
      default:
        return id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _localOrder.length,
      onReorderStart: (_) =>
          NavisHaptics.dragStart(HapticCategory.listsAndMenus),
      onReorderEnd: (_) => NavisHaptics.dragEnd(HapticCategory.listsAndMenus),
      onReorderItem: (oldIndex, newIndex) {
        setState(() {
          final item = _localOrder.removeAt(oldIndex);
          _localOrder.insert(newIndex, item);
        });
        widget.onReorder(_localOrder);
      },
      itemBuilder: (context, index) {
        final id = _localOrder[index];
        final isHidden = widget.hidden.contains(id);
        final needsPage = HomeSectionIds.requiredPage(id);
        final pageOff =
            needsPage != null && widget.hiddenPages.contains(needsPage);
        return Material(
          key: ValueKey(id),
          color: Colors.transparent,
          child: ListTile(
            leading: ReorderableDragStartListener(
              index: index,
              child: const Icon(Icons.drag_handle),
            ),
            title: Text(
              _sectionLabel(id, l10n),
              style: isHidden || pageOff
                  ? theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurface.withAlpha(100),
                    )
                  : null,
            ),
            subtitle: pageOff
                ? Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(switch (needsPage) {
                          LibrarySection.genres =>
                            l10n.homeSectionNeedsGenresPage,
                          LibrarySection.radio =>
                            l10n.homeSectionNeedsRadioPage,
                          _ => l10n.homeSectionNeedsArtistsPage,
                        }),
                      ),
                      TextButton(
                        key: ValueKey<String>('homeSectionTurnOn-$id'),
                        onPressed: () => widget.onTurnOnPage(needsPage),
                        child: Text(l10n.homeSectionTurnOnPage),
                      ),
                    ],
                  )
                : null,
            trailing: NavisSwitch(
              value: !isHidden,
              onChanged: pageOff
                  ? null
                  : (visible) =>
                        widget.onToggleVisibility(id, visible: visible),
            ),
          ),
        );
      },
    );
  }
}

class _LibraryPageReorder extends StatefulWidget {
  const new({
    required this.order,
    required this.visibleSections,
    required this.onReorder,
    required this.onToggleVisibility,
    this.highlighted,
  });

  /// The row shown with a highlight background, if any.
  final LibrarySection? highlighted;
  final List<LibrarySection> order;
  final Set<LibrarySection> visibleSections;
  final ValueChanged<List<LibrarySection>> onReorder;
  final void Function(LibrarySection section, {required bool visible})
  onToggleVisibility;

  @override
  State<_LibraryPageReorder> createState() => _LibraryPageReorderState();
}

class _LibraryPageReorderState extends State<_LibraryPageReorder> {
  late List<LibrarySection> _localOrder;

  @override
  void initState() {
    super.initState();
    _localOrder = List<LibrarySection>.from(widget.order);
  }

  @override
  void didUpdateWidget(covariant _LibraryPageReorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order) {
      _localOrder = List<LibrarySection>.from(widget.order);
    }
  }

  String _sectionLabel(LibrarySection section, AppLocalizations l10n) {
    return switch (section) {
      LibrarySection.albums => l10n.libraryTabAlbums,
      LibrarySection.liked => l10n.libraryTabLiked,
      LibrarySection.artists => l10n.libraryTabArtists,
      LibrarySection.genres => l10n.libraryTabGenres,
      LibrarySection.playlists => l10n.navPlaylists,
      LibrarySection.radio => l10n.navRadio,
    };
  }

  String? _sectionSubtitle(LibrarySection section, AppLocalizations l10n) {
    return switch (section) {
      LibrarySection.albums => null,
      LibrarySection.liked => l10n.appearanceShowLikedPageSubtitle,
      LibrarySection.artists => l10n.appearanceShowArtistsPageSubtitle,
      LibrarySection.genres => l10n.appearanceShowGenresPageSubtitle,
      LibrarySection.playlists => l10n.appearanceShowPlaylistsPageSubtitle,
      LibrarySection.radio => l10n.appearanceShowRadioPageSubtitle,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _localOrder.length,
      onReorderStart: (_) =>
          NavisHaptics.dragStart(HapticCategory.listsAndMenus),
      onReorderEnd: (_) => NavisHaptics.dragEnd(HapticCategory.listsAndMenus),
      onReorderItem: (oldIndex, newIndex) {
        setState(() {
          final item = _localOrder.removeAt(oldIndex);
          _localOrder.insert(newIndex, item);
        });
        widget.onReorder(_localOrder);
      },
      itemBuilder: (context, index) {
        final section = _localOrder[index];
        final visible = widget.visibleSections.contains(section);
        final label = _sectionLabel(section, l10n);
        final titleStyle = !visible
            ? theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurface.withAlpha(100),
              )
            : null;
        final subtitle = _sectionSubtitle(section, l10n);
        return Material(
          key: ValueKey<String>('library-page-${section.name}'),
          borderRadius: NavisShapeData.of(context).mdAll,
          // primaryContainer is near-black in dark themes, so tint the accent.
          color: widget.highlighted == section
              ? theme.colorScheme.primary.withValues(alpha: 0.22)
              : Colors.transparent,
          child: ListTile(
            leading: ReorderableDragStartListener(
              index: index,
              child: const Icon(Icons.drag_handle),
            ),
            title: section == LibrarySection.genres
                ? HighlightedAppearanceOption(
                    highlight: SetupHighlight.genresPage,
                    builder: (context, adornment) =>
                        titleWithAdornment(label, adornment, style: titleStyle),
                  )
                : Text(label, style: titleStyle),
            subtitle: subtitle == null ? null : Text(subtitle),
            trailing: NavisSwitch(
              value: visible,
              onChanged: (enabled) =>
                  widget.onToggleVisibility(section, visible: enabled),
            ),
          ),
        );
      },
    );
  }
}
