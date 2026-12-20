import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';
import 'dart:convert';

import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/home/presentation/home_section_label.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart'
    show remoteCatalogueSeenProvider;
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class InterfaceSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result; the Library
  /// pages group also tints its Genres row (the link from a genre chip while
  /// the page is hidden).
  final SettingsSearchItem? focus;
  final String? focusOpt;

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
    final isDesktop = resolveAdaptiveContextFor(context).useDesktopShell;
    final desktopRuntime = resolveAdaptiveContextFor(context).desktopRuntime;
    // Quick Actions are now always-visible below the home logo; remove from
    // the section reorder list on all platforms.
    final displayOrder = sanitizedOrder
        .where((id) => id != HomeSectionIds.quickActions)
        .toList(growable: false);

    final column = SettingsPaneScope.maybeOf(context)?.previewColumn;
    final sections = <PreviewSection>[
      PreviewSection(
        label: l10n.interfaceSongTitlesHeading,
        stage: const SongTitlesPreviewStage(),
        children: <Widget>[
          AppearanceHeading(
            title: l10n.interfaceSongTitlesHeading,
            level: AppearanceHeadingLevel.section,
            topPadding: NavisSpace.xs,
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
        ],
      ),
      PreviewSection(
        label: l10n.appearanceHomeSectionsLabel,
        stage: const HomeSectionsPreviewStage(),
        children: <Widget>[
          AppearanceHeading(
            title: l10n.appearanceHomeSectionsLabel,
            level: AppearanceHeadingLevel.section,
          ),
          if (!desktopRuntime)
            NavisSwitchListTile(
              title: Text(l10n.appearanceRecommendationsAutoAdvance),
              subtitle: Text(l10n.appearanceRecommendationsAutoAdvanceSub),
              value: ref.watch(homeRecommendationsAutoAdvanceProvider),
              onChanged: (value) async {
                await ref
                    .read(navisDatabaseProvider)
                    .appSettingsDao
                    .updateHomeRecommendationsAutoAdvance(enabled: value);
              },
            ),
          if (!desktopRuntime &&
              ref.watch(homeRecommendationsAutoAdvanceProvider))
            AppearanceChoiceSection(
              title: l10n.appearanceRecommendationsInterval,
              selector: SegmentedButton<int>(
                key: const ValueKey<String>('recommendationsIntervalSelector'),
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero,
                segments: <ButtonSegment<int>>[
                  for (final seconds in recommendationIntervalChoices)
                    ButtonSegment<int>(
                      value: seconds,
                      label: Text(
                        l10n.appearanceRecommendationsIntervalSeconds(seconds),
                        maxLines: 1,
                      ),
                    ),
                ],
                selected: <int>{ref.watch(homeRecommendationsIntervalProvider)},
                onSelectionChanged: (selection) => ref
                    .read(navisDatabaseProvider)
                    .appSettingsDao
                    .updateHomeRecommendationsIntervalSeconds(selection.first),
              ),
            ),
          SettingsCollapsibleGroup(
            leading: const Icon(Icons.tune_rounded),
            title: l10n.interfaceHomeSectionsGroupTitle,
            // The count follows what Home shows: hidden sections and those
            // that wait for a Library page are out. ponytail: at large text
            // it would squeeze the title to one word a line, so it is left
            // out; the open list shows every switch.
            adornment: MediaQuery.textScalerOf(context).scale(16) > 20.8
                ? null
                : Flexible(
                    child: Text(
                      l10n.interfaceHomeSectionsCount(
                        ref.watch(visibleHomeSectionIdsProvider).length,
                        displayOrder.length,
                      ),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
            // Closed, the 18 switches are not built, so Tab skips them. No
            // search item points inside, so nothing needs initiallyExpanded.
            buildCollapsed: false,
            outerPadding: const EdgeInsetsDirectional.symmetric(
              horizontal: NavisSpace.md,
              vertical: NavisSpace.xs,
            ),
            child: _HomeSectionReorder(
              order: displayOrder,
              hidden: sanitizedHidden,
              hiddenPages: ref.watch(homeHiddenPagesProvider),
              onTurnOnPage: (page) async {
                final dao = ref.read(navisDatabaseProvider).appSettingsDao;
                switch (page) {
                  case LibrarySection.genres:
                    await dao.updateShowGenresPage(enabled: true);
                  case LibrarySection.radio:
                    await dao.updateShowRadioPage(enabled: true);
                  case LibrarySection.artists ||
                      LibrarySection.albums ||
                      LibrarySection.liked ||
                      LibrarySection.playlists ||
                      LibrarySection.downloaded:
                    await dao.updateShowArtistsPage(enabled: true);
                }
              },
              onReorder: (newOrder) async {
                final db = ref.read(navisDatabaseProvider);
                await db.appSettingsDao.updateHomeSectionOrder(
                  jsonEncode(newOrder),
                );
              },
              onToggleVisibility: (sectionId, {required visible}) async {
                final db = ref.read(navisDatabaseProvider);
                final current = List<String>.from(sanitizedHidden);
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
          ),
        ],
      ),
      // ponytail: every section is banded; a SliverMainAxisGroup
      // release is the upgrade once an unbanded section ships.
      PreviewSection(
        label: l10n.appearancePagesSectionLabel,
        stage: const LibraryPagesPreviewStage(),
        children: <Widget>[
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
            highlighted: _highlightGenres ? LibrarySection.genres : null,
            order: libraryPageOrder,
            visibleSections: ref.watch(visibleLibrarySectionsProvider).toSet(),
            onReorder: (newOrder) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateLibraryPageOrder(
                encodeLibraryPageOrder(
                  newOrder,
                  downloadedHidden: !ref.read(showDownloadedPageProvider),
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
                  await db.appSettingsDao.updateShowLikedPage(enabled: visible);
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
                  await db.appSettingsDao.updateShowRadioPage(enabled: visible);
                case LibrarySection.downloaded:
                  // No column of its own: the switch is stored with the page
                  // order.
                  await db.appSettingsDao.updateLibraryPageOrder(
                    encodeLibraryPageOrder(
                      libraryPageOrder,
                      downloadedHidden: !visible,
                    ),
                  );
              }
            },
          ),
          if (languageControlVisible) ...[
            LanguageSelector(
              appLocale: appLocale,
              enabled: languageControlEnabled,
              onChanged: (localeCode) async {
                final db = ref.read(navisDatabaseProvider);
                await db.appSettingsDao.updateAppLocale(localeCode);
              },
            ),
          ],
        ],
      ),
      // Offered once a search on this server has returned a remote item.
      if (ref.watch(remoteCatalogueSeenProvider).asData?.value ?? false)
        PreviewSection(
          label: l10n.interfaceSearchHeading,
          stage: const SongTitlesPreviewStage(),
          children: <Widget>[
            AppearanceHeading(
              title: l10n.interfaceSearchHeading,
              level: AppearanceHeadingLevel.section,
            ),
            SettingsSearchTarget(
              item: SettingsSearchItem.showRemoteResults,
              child: NavisSwitchListTile(
                key: const ValueKey<String>('showRemoteResultsSwitch'),
                contentPadding: appearanceSwitchPadding(context),
                title: Text(l10n.searchShowRemoteResultsLabel),
                subtitle: Text(l10n.searchShowRemoteResultsSub),
                value: ref.watch(showRemoteSearchResultsProvider),
                onChanged: (enabled) => ref
                    .read(navisDatabaseProvider)
                    .appSettingsDao
                    .updateShowRemoteSearchResults(enabled: enabled),
              ),
            ),
          ],
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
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
        opt: widget.focusOpt,
        child: AppearanceVisitScope(
          child: SettingsPageWidth(
            // The preview column takes the whole page column.
            fill: column != null,
            child: column != null
                // A page with room keeps the preview in its own column.
                ? SectionPreviewScrollView(
                    // A search result opens at its row (the Library pages
                    // group for a Genres link): build every section to find it.
                    scrollCacheExtent: widget.focus != null
                        ? const ScrollCacheExtent.pixels(20000)
                        : null,
                    sections: sections,
                  )
                : DockInsetBuilder(
                    builder: (context, dockInset) => ListView(
                      scrollCacheExtent: widget.focus != null
                          ? const ScrollCacheExtent.pixels(20000)
                          : null,
                      padding: EdgeInsets.only(bottom: dockInset),
                      children: <Widget>[
                        ...sections.first.children,
                        _InlinePreview(
                          label: sections.first.label,
                          stage: sections.first.stage,
                        ),
                        for (final section in sections.skip(1))
                          ...section.children,
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The Song Titles stage in a card under its switch (phones and any page
/// without a preview column): label over the stage, never read or focused.
class _InlinePreview extends StatelessWidget {
  const new({required this.label, required this.stage});

  final String label;
  final Widget stage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = NavisShapeData.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppearanceLayout.gutterOf(context),
        NavisSpace.xs,
        AppearanceLayout.gutterOf(context),
        NavisSpace.xs,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          border: Border.all(color: theme.dividerColor),
          borderRadius: shape.mdAll,
        ),
        child: Padding(
          padding: const EdgeInsets.all(NavisSpace.sm),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  AppLocalizations.of(context)!.appearancePreviewLabel(label),
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: NavisSpace.xs),
                SizedBox(
                  height: _inlinePreviewHeight,
                  // The label is the one semantic node: the stage is
                  // decorative.
                  child: ExcludeFocus(
                    child: AbsorbPointer(child: ExcludeSemantics(child: stage)),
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

/// Room for the 48 dp sample row plus breathing space.
const double _inlinePreviewHeight = 64;

String _localeLabel(Locale locale, AppLocalizations l10n) {
  switch (locale.languageCode) {
    case 'en':
      return l10n.appearanceLanguageEnglish;
    default:
      return locale.languageCode;
  }
}

/// The app-language value row. Public for tests: the page shows it only when
/// `NAVIS_SHOW_LANGUAGE_SETTINGS` is defined.
@visibleForTesting
class LanguageSelector extends StatelessWidget {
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
    // System default is the empty code: the sheet's choices are non-null.
    return SettingsChoiceRow<String>(
      searchItem: null,
      key: const ValueKey<String>('interfaceLanguage'),
      keyPrefix: 'interface-language',
      title: l10n.appearanceLanguageLabel,
      subtitle: enabled ? null : l10n.appearanceLanguageUnavailable,
      enabled: enabled,
      current: appLocale ?? '',
      choices: <SettingsChoice<String>>[
        SettingsChoice<String>('', l10n.appearanceLanguageSystemDefault),
        for (final locale in AppLocalizations.supportedLocales)
          SettingsChoice<String>(
            locale.languageCode,
            _localeLabel(locale, l10n),
          ),
      ],
      onChanged: (code) => onChanged(code.isEmpty ? null : code),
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
              homeSectionLabel(l10n, id),
              // A switched-off section keeps its full title: the switch shows
              // the state. Only a section that waits for a page dims.
              style: pageOff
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

/// Library Tabs rows share one height: a two-line subtitle (the phone case)
/// makes a ListTile 80, and the one-line ones and Albums are held to it.
const double _libraryTabRowHeight = 80;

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

  String? _sectionSubtitle(LibrarySection section, AppLocalizations l10n) {
    return switch (section) {
      LibrarySection.albums => null,
      LibrarySection.liked => l10n.appearanceShowLikedPageSubtitle,
      LibrarySection.artists => l10n.appearanceShowArtistsPageSubtitle,
      LibrarySection.genres => l10n.appearanceShowGenresPageSubtitle,
      LibrarySection.playlists => l10n.appearanceShowPlaylistsPageSubtitle,
      LibrarySection.radio => l10n.appearanceShowRadioPageSubtitle,
      LibrarySection.downloaded => l10n.appearanceShowDownloadedPageSubtitle,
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
        final label = librarySectionLabel(l10n, section);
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
            minTileHeight: _libraryTabRowHeight,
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
