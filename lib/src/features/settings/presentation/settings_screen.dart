import 'dart:async';

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:go_router/go_router.dart';
import 'package:navis/src/features/equalizer/data/eq_platform_support.dart';
import 'package:navis/src/features/settings/domain/update_delivery_resolver.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/navigation_history.dart' show topLocationOf;
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart'
    show remoteCatalogueSeenProvider;
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart'
    show downloadsInFilesAppProvider;
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart'
    show EqPreset;
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show waveformPlatformSupported;
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/features/settings/presentation/settings_scroll_provider.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart' show EscapeClearsText;
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  // Shared by the phone, tablet and desktop lists; only one is shown.
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  // Keeps the field's focus when a rotation moves it (top <-> bottom).
  final _fieldKey = GlobalKey();
  final _resultsFocus = _searchResultsFocusNode();
  final _searchFocus = FocusNode();

  void _clearSearch() => setState(_searchController.clear);

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _resultsFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // At two-pane widths the index is the list; this page is the open page.
    if (SettingsPaneScope.maybeOf(context) != null) {
      return const _SettingsPaneRoot();
    }
    ref.listen(settingsScrollToTopRequestProvider, (previous, next) {
      _clearSearch();
      _scrollToTop(context, _scrollController);
    });
    ref.listen(
      settingsSearchFocusRequestProvider,
      (previous, next) => unawaited(
        _focusSearchField(_scrollController, _fieldKey, _searchFocus),
      ),
    );
    final l10n = AppLocalizations.of(context)!;
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final adaptiveLayoutClass = adaptiveContext.adaptiveLayoutClass;
    final compactWideLandscapeMode = adaptiveContext.useCompactWideLandscape;
    final compactHorizontalInset = compactWideLandscapeMode ? 10.0 : 12.0;
    final tabletMode =
        !adaptiveContext.useDesktopShell &&
        adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
    final groups = _settingsGroups(ref, l10n, adaptiveContext);
    final desktopShell = adaptiveContext.useDesktopShell;
    final (:field, :results, :searching) = _settingsSearchParts(
      context: context,
      ref: ref,
      l10n: l10n,
      groups: groups,
      controller: _searchController,
      fieldKey: _fieldKey,
      resultsFocus: _resultsFocus,
      searchFocus: _searchFocus,
      desktopShell: desktopShell,
      inDock:
          !desktopShell &&
          !tabletMode &&
          MediaQuery.orientationOf(context) == Orientation.portrait,
      onChanged: () => setState(() {}),
      onClear: _clearSearch,
    );

    if (!desktopShell && !tabletMode) {
      final portraitPhone =
          MediaQuery.orientationOf(context) == Orientation.portrait;
      final docked = DockFrame.maybeOf(context)?.docked ?? false;
      return Scaffold(
        appBar: portraitPhone
            ? null
            : AppBar(
                title: Text(l10n.settingsTitle),
                actions: const <Widget>[OfflineGlyph()],
              ),
        body: SafeArea(
          top: portraitPhone,
          // Portrait: the dock card sits at the very bottom, so the shell's
          // bottom padding is not taken twice.
          bottom: !portraitPhone,
          child: Column(
            children: <Widget>[
              Expanded(
                child: ListView(
                  controller: _scrollController,
                  padding: EdgeInsets.only(
                    top: 12,
                    // Clears the halo of the dock card under the list end;
                    // the flat Docked block has none.
                    bottom: portraitPhone && !docked ? kDockHaloReach : 0,
                  ),
                  children: <Widget>[
                    // Landscape has no room for a bottom field with the
                    // keyboard up, so it sits at the top there.
                    if (portraitPhone)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: OfflineGlyphTitle(
                          child: Semantics(
                            header: true,
                            child: Text(
                              l10n.settingsTitle,
                              style: Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      )
                    else
                      field,
                    if (searching)
                      results
                    else
                      for (final group in groups.entries) ...<Widget>[
                        _groupLabel(
                          context,
                          group.key,
                          const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                          header: true,
                        ),
                        for (final entry in group.value)
                          ListTile(
                            leading: Icon(entry.icon),
                            title: Text(entry.title),
                            subtitle: entry.subtitle == null
                                ? null
                                : Text(entry.subtitle!),
                            trailing: entry.trailing,
                            enabled: entry.enabled,
                            onTap: entry.enabled
                                ? () => _open(context, ref, entry)
                                : null,
                          ),
                      ],
                  ],
                ),
              ),
              // Portrait: one dock card with the mini player, pinned above
              // the keyboard (the Scaffold shrinks the body by the insets).
              if (portraitPhone) DockFieldCard(field: field),
            ],
          ),
        ),
      );
    }

    if (tabletMode) {
      final maxWidth = adaptiveLayoutClass == AdaptiveLayoutClass.tabletExpanded
          ? (compactWideLandscapeMode ? double.infinity : 980.0)
          : 860.0;
      final tabletList = DockInsetBuilder(
        builder: (context, dockInset) => ListView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(
            compactHorizontalInset,
            12,
            compactHorizontalInset,
            20 + dockInset,
          ),
          children: <Widget>[
            field,
            if (searching)
              results
            else
              for (final group in groups.entries) ...<Widget>[
                if (compactWideLandscapeMode) ...<Widget>[
                  _groupLabel(
                    context,
                    group.key,
                    const EdgeInsets.fromLTRB(4, 10, 4, 4),
                  ),
                  for (final entry in group.value)
                    ListTile(
                      leading: Icon(entry.icon),
                      title: Text(entry.title),
                      subtitle: entry.subtitle == null
                          ? null
                          : Text(entry.subtitle!),
                      trailing: entry.trailing,
                      enabled: entry.enabled,
                      onTap: entry.enabled
                          ? () => _open(context, ref, entry)
                          : null,
                    ),
                  const SizedBox(height: 8),
                ] else ...<Widget>[
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _groupLabel(
                          context,
                          group.key,
                          const EdgeInsets.fromLTRB(16, 14, 16, 6),
                        ),
                        for (final entry in group.value)
                          ListTile(
                            leading: Icon(entry.icon),
                            title: Text(entry.title),
                            subtitle: entry.subtitle == null
                                ? null
                                : Text(entry.subtitle!),
                            trailing: entry.trailing,
                            enabled: entry.enabled,
                            onTap: entry.enabled
                                ? () => _open(context, ref, entry)
                                : null,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
          ],
        ),
      );
      return Scaffold(
        appBar: AppBar(
          title: Text(l10n.settingsTitle),
          actions: const <Widget>[OfflineGlyph()],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          left: !compactWideLandscapeMode,
          right: !compactWideLandscapeMode,
          child: compactWideLandscapeMode
              ? tabletList
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: tabletList,
                  ),
                ),
        ),
      );
    }

    final desktopIconsOnly = DesktopNavigationPresentationScope.iconsOnlyOf(
      context,
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              24,
              desktopIconsOnly ? 20 : 16,
              24,
              24 + dockInset,
            ),
            children: <Widget>[
              if (desktopIconsOnly) ...<Widget>[
                NavisSectionHeader(
                  title: l10n.settingsTitle,
                  compact: true,
                  maxLines: null,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 10),
                  child: Text(
                    l10n.settingsDesktopWorkspaceSubtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
              ],
              field,
              if (searching)
                results
              else
                for (final group in groups.entries) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                    child: Text(
                      group.key,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  for (final entry in group.value)
                    DesktopListRow(
                      leading: Icon(entry.icon),
                      title: entry.title,
                      subtitle: entry.subtitle,
                      trailing: entry.trailing,
                      onTap: entry.enabled
                          ? () => _open(context, ref, entry)
                          : null,
                    ),
                ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A group label of the phone and tablet lists: the board's primary-coloured
/// heading. The desktop list and index keep their own muted labels.
Widget _groupLabel(
  BuildContext context,
  String text,
  EdgeInsetsGeometry padding, {
  bool header = false,
}) {
  final theme = Theme.of(context);
  final label = Text(
    text,
    style: theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.w600,
    ),
  );
  return Padding(
    padding: padding,
    child: header ? Semantics(header: true, child: label) : label,
  );
}

/// The index rows, in render order on every layout (About is last). One
/// builder for the list, the two-pane index and search, so platform gating is
/// shared.
Map<String, List<_SettingsEntry>> _settingsGroups(
  WidgetRef ref,
  AppLocalizations l10n,
  AdaptiveContext adaptiveContext,
) {
  final appearanceHasNewOptions = ref.watch(appearanceHasNewOptionsProvider);
  final interfaceHasNewOptions = ref.watch(interfaceHasNewOptionsProvider);
  final playbackHasNewOptions = ref.watch(playbackHasNewOptionsProvider);
  final quickHasNewOptions = ref.watch(quickCustomizationHasNewOptionsProvider);
  final newOptionsTag = NewFeatureTag(
    semanticsLabel: l10n.settingsAppearanceNewOptionsSemantics,
  );
  final castEqBlocked = ref.watch(
    castFeatureUnavailableProvider(CastFeature.eq),
  );
  final eqSupported =
      ref.watch(eqCapabilitiesProvider).supported && !castEqBlocked;
  final unavailableCount =
      ref.watch(pendingUnavailableCountProvider).asData?.value ?? 0;
  return <String, List<_SettingsEntry>>{
    l10n.settingsGroupServerAccounts: <_SettingsEntry>[
      _SettingsEntry(
        icon: Icons.dns_outlined,
        title: l10n.settingsServerTitle,
        subtitle: l10n.settingsServerSubtitle,
        page: SettingsPage.server,
      ),
      _SettingsEntry(
        icon: Icons.hub_outlined,
        title: l10n.integrationsTitle,
        subtitle: l10n.integrationsSubtitle,
        page: SettingsPage.integrations,
      ),
    ],
    l10n.settingsGroupPlayback: <_SettingsEntry>[
      _SettingsEntry(
        icon: Icons.graphic_eq_outlined,
        title: l10n.settingsPlaybackTitle,
        subtitle: l10n.settingsPlaybackSubtitle,
        page: SettingsPage.playback,
        adornment: playbackHasNewOptions ? newOptionsTag : null,
      ),
      _SettingsEntry(
        icon: Icons.equalizer_outlined,
        title: l10n.eqTitle,
        subtitle: castEqBlocked
            ? l10n.castNotAvailableWhileCasting
            : eqSupported
            ? l10n.eqSubtitle
            : l10n.eqUnavailable,
        page: SettingsPage.equalizer,
        enabled: eqSupported,
      ),
    ],
    l10n.settingsGroupLibraryStorage: <_SettingsEntry>[
      _SettingsEntry(
        icon: Icons.sync_outlined,
        title: l10n.settingsSyncTitle,
        subtitle: l10n.settingsSyncSubtitle,
        page: SettingsPage.sync,
      ),
      _SettingsEntry(
        icon: Icons.download_outlined,
        title: l10n.downloadsTitle,
        subtitle: l10n.settingsDownloadsSubtitle,
        page: SettingsPage.downloads,
      ),
      _SettingsEntry(
        icon: Icons.folder_copy_outlined,
        title: l10n.settingsCacheTitle,
        subtitle: l10n.settingsCacheSubtitle,
        page: SettingsPage.cache,
      ),
      _SettingsEntry(
        icon: Icons.playlist_remove_outlined,
        title: l10n.unavailableReviewTitle,
        subtitle: unavailableCount > 0
            ? l10n.settingsUnavailableItemsSubtitle(unavailableCount)
            : null,
        page: SettingsPage.unavailableItems,
      ),
    ],
    l10n.settingsGroupLookFeel: <_SettingsEntry>[
      _SettingsEntry(
        icon: Icons.palette_outlined,
        title: l10n.settingsAppearanceTitle,
        subtitle: l10n.settingsAppearanceSubtitle,
        page: SettingsPage.appearance,
        adornment: appearanceHasNewOptions ? newOptionsTag : null,
      ),
      _SettingsEntry(
        icon: Icons.dashboard_customize_outlined,
        title: l10n.settingsInterfaceTitle,
        subtitle: l10n.settingsInterfaceSubtitle,
        page: SettingsPage.interface,
        adornment: interfaceHasNewOptions ? newOptionsTag : null,
      ),
      _SettingsEntry(
        icon: Icons.notifications_none_rounded,
        title: l10n.notificationsSettingsTitle,
        subtitle: l10n.notificationsSettingsSubtitle,
        page: SettingsPage.notifications,
      ),
      // Desktop haptics are silent, so there is nothing to set there.
      if (adaptiveContext.desktopRuntime)
        _SettingsEntry(
          icon: Icons.desktop_windows_outlined,
          title: l10n.desktopSettingsTitle,
          subtitle: l10n.desktopSettingsSubtitle,
          page: SettingsPage.desktop,
        )
      else
        _SettingsEntry(
          icon: Icons.vibration_outlined,
          title: l10n.hapticsTitle,
          subtitle: l10n.hapticsSubtitle,
          page: SettingsPage.haptics,
        ),
    ],
    l10n.settingsGroupHelpAbout: <_SettingsEntry>[
      _SettingsEntry(
        icon: Icons.auto_awesome_outlined,
        title: l10n.settingsRunQuickCustomizationTitle,
        subtitle: l10n.settingsRunQuickCustomizationSubtitle,
        adornment: quickHasNewOptions ? newOptionsTag : null,
      ),
      _SettingsEntry(
        icon: Icons.info_outline,
        title: l10n.aboutTitle,
        subtitle: null,
        page: SettingsPage.about,
      ),
    ],
  };
}

/// The node that groups the result rows, so Down from the field can reach the
/// first of them. It takes no focus itself and is skipped by Tab.
FocusNode _searchResultsFocusNode() => FocusNode(
  debugLabel: 'settings search results',
  canRequestFocus: false,
  skipTraversal: true,
);

/// The search field, its results and whether a query is typed, shared by the
/// Settings list and the two-pane index. In the list a result opens by
/// pushing, so the query is still there on back; in the pane it replaces the
/// open page (the index and its query stay in view) and reveals its row.
({Widget field, Widget results, bool searching}) _settingsSearchParts({
  required BuildContext context,
  required WidgetRef ref,
  required AppLocalizations l10n,
  required Map<String, List<_SettingsEntry>> groups,
  required TextEditingController controller,
  required GlobalKey fieldKey,
  required FocusNode resultsFocus,
  required FocusNode searchFocus,
  required bool desktopShell,
  bool inDock = false,
  required VoidCallback onChanged,
  required VoidCallback onClear,
}) {
  final phoneNavBar = showsNavBarStyleRow(context);
  final query = effectiveFilterQuery(controller.text);
  final searching = query.isNotEmpty;
  // Categories come from the groups, so platform gating is shared; a row is
  // searchable while its category is listed.
  final categories = <SettingsSearchEntry>[
    for (final group in groups.values)
      for (final entry in group)
        if (entry.enabled)
          SettingsSearchEntry(
            title: entry.title,
            icon: entry.icon,
            page: entry.page,
            subtitle: entry.subtitle,
            keywords: settingsCategoryKeywords(entry.page, l10n),
          ),
  ];
  final lexicon = SettingsSearchLexicon.of(l10n);
  final hits = !searching
      ? const <SettingsSearchHit>[]
      : searchSettings(
          query,
          settingsSearchEntries(
            categories,
            l10n,
            touchDock: showsMiniPlayerStyleRow(context),
            phoneNav: phoneNavBar,
            playerMerge: showsPlayerSeparationRow(
              context,
              navBarStyle: ref.watch(
                appSettingsProvider.select(
                  (s) => s.asData?.value.navBarStyle ?? 'floating',
                ),
              ),
              miniPlayerStyle: ref.watch(
                appSettingsProvider.select(
                  (s) =>
                      s.asData?.value.miniPlayerStyleFor(
                        phoneNavBar: phoneNavBar,
                      ) ??
                      'floating',
                ),
              ),
            ),
            desktop: showsLyricsModeStyleRow(context),
            casting: ref.watch(castingEnabledProvider),
            fastSeek: navisFastSeekSupported(),
            waveform: waveformPlatformSupported,
            mobileData: !isDesktopRuntime,
            customFolder: !ref.watch(downloadsInFilesAppProvider),
            updateUi: updateUiAvailable,
            android: showsAndroidAutoRow(context),
            remoteCatalogue:
                ref.watch(remoteCatalogueSeenProvider).asData?.value ?? false,
            // Saved presets come from the controller the EQ screen reads;
            // it is not started where the Equalizer page is not listed.
            savedEqPresets:
                categories.any((c) => c.page == SettingsPage.equalizer)
                ? ref.watch(
                    equalizerProvider.select(
                      (s) => s.asData?.value.presets ?? const <EqPreset>[],
                    ),
                  )
                : const <EqPreset>[],
          ),
          lexicon: lexicon,
        );
  final inPane = settingsInPane(context);
  void open(SettingsSearchHit hit) {
    final item = hit.entry.item;
    if (item != null) {
      if (inPane) {
        NavService.showSettingsLocation(
          context,
          ref,
          AppRoutes.settingsFocus(item, opt: hit.opt),
        );
      } else {
        NavService.openSettingsTarget(context, ref, item, opt: hit.opt);
      }
    } else if (hit.entry.page case final page?) {
      if (inPane) {
        NavService.showSettingsLocation(context, ref, page.location);
      } else {
        NavService.openSettingsPage(context, ref, page);
      }
    } else {
      NavService.openOnboardingReview(context, ref);
    }
  }

  // The search field and the results that replace the group list.
  final field = Focus(
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      // Escape clears any text, even whitespace that is not a search yet, on
      // every layout (the shell's Escape policy also covers tablets).
      if (event.logicalKey == LogicalKeyboardKey.escape &&
          controller.text.isNotEmpty) {
        onClear();
        return KeyEventResult.handled;
      }
      // Enter opens the first result and Down moves to it: a key event comes
      // from a hardware keyboard, on every layout.
      if (searching &&
          event.logicalKey == LogicalKeyboardKey.enter &&
          hits.isNotEmpty) {
        open(hits.first);
        return KeyEventResult.handled;
      }
      if (searching && event.logicalKey == LogicalKeyboardKey.arrowDown) {
        final first = resultsFocus.traversalDescendants.firstOrNull;
        if (first != null) {
          first.requestFocus();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
    child: EscapeClearsText(
      child: ListFilterField(
        fieldKey: fieldKey,
        focusNode: searchFocus,
        controller: controller,
        hint: l10n.settingsSearchHint,
        onChanged: (_) => onChanged(),
        onClear: onClear,
        alignWithContent: false,
        pill: !desktopShell,
        inDock: inDock,
      ),
    ),
  );
  final results = _SettingsSearchResults(
    hits: hits,
    query: query,
    desktop: desktopShell,
    filler: settingsQueryIsFiller(query, lexicon),
    focus: resultsFocus,
    onOpen: open,
    onPick: (text) {
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      onChanged();
    },
  );
  return (field: field, results: results, searching: searching);
}

/// Scrolls [controller] back to the top, without animation under Reduce Motion.
void _scrollToTop(BuildContext context, ScrollController controller) {
  if (!controller.hasClients) return;
  if (MotionPolicy.of(context).reduceMotion) {
    controller.jumpTo(0);
  } else {
    controller.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }
}

/// Brings the search field into view and focuses it (Ctrl/Cmd+F). The list
/// drops a field that is scrolled far away, so focus is asked for only once the
/// field is built again; a request on a detached node would fire later. The
/// list jumps: during an animated scroll another surface could cover the field
/// before it takes focus.
Future<void> _focusSearchField(
  ScrollController controller,
  GlobalKey fieldKey,
  FocusNode focus,
) async {
  final field = fieldKey.currentContext;
  // The portrait dock's field is outside the list, which then stays put.
  if (field == null || Scrollable.maybeOf(field) != null) {
    if (controller.hasClients) controller.jumpTo(0);
    await WidgetsBinding.instance.endOfFrame;
  }
  if (fieldKey.currentContext != null) focus.requestFocus();
}

/// Settings beside its pages: the category index on the left and the open page
/// on the right, while the window is wide enough ([settingsTwoPane]). Below
/// that it returns [child] untouched, so pages push full screen as before.
///
/// [child] is the Settings branch's navigator. It keeps its state when the
/// window crosses the gate, so the open page survives a resize.
class SettingsPaneShell extends StatefulWidget {
  const new({required this.child, required this.active, super.key});

  final Widget child;

  /// Whether the Settings branch is the one on screen. The index is built
  /// once it has been, so its providers do not start with the app.
  final bool active;

  @override
  State<SettingsPaneShell> createState() => _SettingsPaneShellState();
}

class _SettingsPaneShellState extends State<SettingsPaneShell> {
  bool _visited = false;

  @override
  Widget build(BuildContext context) {
    _visited |= widget.active;
    final adaptive = resolveAdaptiveContextFor(context);
    final window = MediaQuery.sizeOf(context);
    final desktopShell = adaptive.useDesktopShell;
    final child = widget.child;
    if (!_visited ||
        !settingsTwoPane(
          desktopShell: desktopShell,
          phoneFormFactor: adaptive.isPhoneFormFactor,
          windowWidth: window.width,
        )) {
      return child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = settingsPaneLayout(
          body: constraints.maxWidth,
          desktopShell: desktopShell,
        );
        return SettingsPaneScope(
          pageColumn: layout.pageColumn,
          previewColumn: layout.previewColumn,
          child: desktopShell
              ? _desktopPane(context, child)
              : _touchPane(child),
        );
      },
    );
  }

  /// Native desktop: a flush panel in the sidebar's colour, then the
  /// navigator inset 24 from the panel and the window edge.
  Widget _desktopPane(BuildContext context, Widget navigator) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final oled = NavisColorStyleData.of(context).oled;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FocusTraversalGroup(
          child: SizedBox(
            width: kSettingsIndexWidth,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: oled ? colors.surface : colors.surfaceContainerLow,
                border: BorderDirectional(
                  end: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: const _SettingsIndexPane(),
            ),
          ),
        ),
        const SizedBox(width: kSettingsPaneInset),
        Expanded(
          child: FocusTraversalGroup(
            // Page titles start with the options below them (panel + 48).
            child: Theme(
              data: theme.copyWith(
                appBarTheme: theme.appBarTheme.copyWith(
                  titleSpacing: kSettingsPaneInset,
                  centerTitle: false,
                  // The bar spans only the inset navigator, so Material's
                  // scrolled-under tint would leave 24 px strips beside it.
                  // Keep one colour and mark scrolled content with a hairline:
                  // AppBar resolves no shape per state, so it is the shadow of
                  // a 0.5 elevation in outlineVariant.
                  backgroundColor:
                      theme.appBarTheme.backgroundColor ?? colors.surface,
                  surfaceTintColor: Colors.transparent,
                  scrolledUnderElevation: 0.5,
                  shadowColor: colors.outlineVariant,
                ),
              ),
              child: navigator,
            ),
          ),
        ),
        const SizedBox(width: kSettingsPaneInset),
      ],
    );
  }

  /// Touch: the floating index and the page, 32 from the window edges.
  Widget _touchPane(Widget navigator) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSettingsPaneTouchGutter),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FocusTraversalGroup(
          child: const SizedBox(
            width: kSettingsIndexWidth,
            child: _SettingsIndexPane(),
          ),
        ),
        const SizedBox(width: kSettingsPaneGap),
        Expanded(child: FocusTraversalGroup(child: navigator)),
      ],
    ),
  );
}

/// What the Settings root page shows in two-pane mode: Playback, the page that
/// opens first. Once another page covers the root it shows nothing, so one
/// Playback form is alive instead of two that would overwrite each other.
class _SettingsPaneRoot extends StatefulWidget {
  const new();

  @override
  State<_SettingsPaneRoot> createState() => _SettingsPaneRootState();
}

class _SettingsPaneRootState extends State<_SettingsPaneRoot> {
  bool _covered = false;

  @override
  Widget build(BuildContext context) {
    final delegate = GoRouter.of(context).routerDelegate;
    return ListenableBuilder(
      listenable: delegate,
      builder: (context, _) {
        final path = topLocationOf(delegate.currentConfiguration).path;
        // Another tab's location says nothing about this stack: keep the last
        // answer while it is away.
        if (path == AppRoutes.settings ||
            path.startsWith('${AppRoutes.settings}/')) {
          _covered = path != AppRoutes.settings;
        }
        return _covered
            ? const SizedBox.shrink()
            : const PlaybackSettingsScreen();
      },
    );
  }
}

/// The category index of two-pane Settings: the title, the search field and
/// the groups (or the results), with the row of the open page selected.
class _SettingsIndexPane extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_SettingsIndexPane> createState() => _SettingsIndexPaneState();
}

class _SettingsIndexPaneState extends ConsumerState<_SettingsIndexPane> {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final _fieldKey = GlobalKey();
  final _resultsFocus = _searchResultsFocusNode();
  final _searchFocus = FocusNode();

  void _clearSearch() => setState(_searchController.clear);

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _resultsFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _open(_SettingsEntry entry) {
    final page = entry.page;
    if (page == null) {
      NavService.openOnboardingReview(context, ref);
    } else {
      NavService.showSettingsLocation(context, ref, page.location);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsScrollToTopRequestProvider, (previous, next) {
      _clearSearch();
      _scrollToTop(context, _scrollController);
    });
    ref.listen(
      settingsSearchFocusRequestProvider,
      (previous, next) => unawaited(
        _focusSearchField(_scrollController, _fieldKey, _searchFocus),
      ),
    );
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final adaptive = resolveAdaptiveContextFor(context);
    final desktop = adaptive.useDesktopShell;
    final groups = _settingsGroups(ref, l10n, adaptive);
    final (:field, :results, :searching) = _settingsSearchParts(
      context: context,
      ref: ref,
      l10n: l10n,
      groups: groups,
      controller: _searchController,
      fieldKey: _fieldKey,
      resultsFocus: _resultsFocus,
      searchFocus: _searchFocus,
      desktopShell: desktop,
      onChanged: () => setState(() {}),
      onClear: _clearSearch,
    );
    final delegate = GoRouter.of(context).routerDelegate;
    // Title and group labels line up with the row text (16 in the 12 padding).
    final inset = desktop ? 16.0 : 4.0;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        right: false,
        bottom: false,
        child: ListenableBuilder(
          listenable: delegate,
          builder: (context, _) {
            final selected = settingsPageAt(
              topLocationOf(delegate.currentConfiguration),
            );
            return DockInsetBuilder(
              builder: (context, dockInset) => ListView(
                controller: _scrollController,
                padding: desktop
                    ? EdgeInsets.fromLTRB(12, 24, 12, 24 + dockInset)
                    : EdgeInsets.only(top: 16, bottom: 24 + dockInset),
                children: <Widget>[
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, 4, 8),
                    child: Semantics(
                      header: true,
                      child: Text(
                        l10n.settingsTitle,
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                  ),
                  field,
                  if (searching)
                    results
                  else
                    for (final group in groups.entries) ...<Widget>[
                      Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(
                          inset,
                          16,
                          4,
                          6,
                        ),
                        child: Text(
                          group.key,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      for (final entry in group.value)
                        _IndexRow(
                          entry: entry,
                          desktop: desktop,
                          selected:
                              entry.page != null && entry.page == selected,
                          onTap: entry.enabled ? () => _open(entry) : null,
                        ),
                    ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// One index row. The selected row has a filled rounded background, a primary
/// icon and a bolder title, and says so to screen readers.
class _IndexRow extends StatelessWidget {
  const new({
    required this.entry,
    required this.desktop,
    required this.selected,
    required this.onTap,
  });

  final _SettingsEntry entry;
  final bool desktop;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = NavisShapeData.of(context);
    final icon = Icon(entry.icon, color: selected ? colors.primary : null);
    final Widget row;
    if (desktop) {
      row = Material(
        color: selected ? colors.surfaceContainerHighest : Colors.transparent,
        borderRadius: shape.mdAll,
        child: DefaultTextStyle.merge(
          style: selected ? const TextStyle(fontWeight: FontWeight.w600) : null,
          child: DesktopListRow(
            leading: icon,
            title: entry.title,
            subtitle: entry.subtitle,
            trailing: entry.adornment,
            onTap: onTap,
          ),
        ),
      );
    } else {
      // Its own Material keeps the tile's Ink inside the list viewport (the
      // one above the list also covers the status-bar inset).
      row = Material(
        type: MaterialType.transparency,
        child: ListTile(
          selected: selected,
          selectedTileColor: colors.surfaceContainerHighest,
          shape: RoundedRectangleBorder(borderRadius: shape.mdAll),
          leading: icon,
          title: Text(
            entry.title,
            style: selected
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
          ),
          subtitle: entry.subtitle == null ? null : Text(entry.subtitle!),
          trailing: entry.adornment,
          onTap: onTap,
        ),
      );
    }
    // ListTile reports its own selected state.
    return desktop ? Semantics(selected: selected, child: row) : row;
  }
}

/// The count line, rows and empty states that replace the group list while a
/// query is typed. Hosts pass [onOpen] to decide what a result does and
/// [onPick] to fill the field from a suggestion chip.
class _SettingsSearchResults extends StatelessWidget {
  const new({
    required this.hits,
    required this.query,
    required this.desktop,
    required this.filler,
    required this.focus,
    required this.onOpen,
    required this.onPick,
  });

  final List<SettingsSearchHit> hits;
  final String query;
  final bool desktop;

  /// The query is only filler words: suggest instead of "nothing matches".
  final bool filler;
  final FocusNode focus;
  final ValueChanged<SettingsSearchHit> onOpen;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    if (hits.isEmpty) {
      return _SettingsSearchSuggestions(
        title: filler
            ? l10n.settingsSearchTryTitle
            : l10n.settingsSearchNoResultsTitle(query),
        subtitle: filler ? null : l10n.settingsSearchNoResultsSubtitle,
        chips:
            (filler
                    ? l10n.settingsSearchSuggestions
                    : l10n.settingsSearchNoneSuggestions)
                .split('|'),
        onPick: onPick,
      );
    }
    // One list child, so the rows keep their own semantics nodes.
    return Semantics(
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 4),
              child: Text(
                l10n.settingsSearchResultCount(hits.length),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Focus(
            focusNode: focus,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final hit in hits)
                  _ResultRow(
                    hit: hit,
                    desktop: desktop,
                    onOpen: () => onOpen(hit),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A plain line (and optional hint) over centred suggestion chips: the empty
/// state ("Try Searching For") and the none state ("Nothing Matches “x”").
/// A chip is the phrase it fills the field with.
class _SettingsSearchSuggestions extends StatelessWidget {
  const new({
    required this.title,
    required this.subtitle,
    required this.chips,
    required this.onPick,
  });

  final String title;
  final String? subtitle;
  final List<String> chips;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      explicitChildNodes: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 32, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Semantics(
              liveRegion: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: subtitle == null
                    ? theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      )
                    : theme.textTheme.titleMedium,
              ),
            ),
            if (subtitle != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final chip in chips)
                  ActionChip(
                    label: Text(chip),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    onPressed: () => onPick(chip),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One search result: title, breadcrumb, accent why-line, and on the right
/// the current value (AppSettings rows only) and a chevron. From text 1.3 the
/// value moves into the breadcrumb line. The whole row is the 48 dp target.
class _ResultRow extends ConsumerWidget {
  const new({required this.hit, required this.desktop, required this.onOpen});

  final SettingsSearchHit hit;
  final bool desktop;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final entry = hit.entry;
    final item = entry.item;
    final settings = item == null ? null : ref.watch(appSettingsProvider).value;
    final value = settings == null
        ? null
        : settingsSearchValue(
            item!,
            settings,
            l10n,
            castNoCrossfade: ref.watch(
              castFeatureUnavailableProvider(CastFeature.crossfade),
            ),
            castNoReplayGain: ref.watch(
              castFeatureUnavailableProvider(CastFeature.replayGain),
            ),
          );
    final path = entry.path ?? entry.subtitle;
    final why = _whyLine(hit.why, l10n);
    final valueInSubtitle = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final suffix = <String>[
      if (hit.why == null && hit.keyword != null) hit.keyword!,
      if (valueInSubtitle && value != null) value,
    ].join(' · ');
    final subtitle = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (path != null)
          _Breadcrumb(path: path, suffix: suffix.isEmpty ? null : suffix),
        if (why != null)
          Text.rich(
            _boldRuns(
              why.text,
              why.ranges,
              TextStyle(color: theme.colorScheme.primary),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
    // A row whose landing is a choice list shows the list icon.
    final opensList =
        (entry.options?.isNotEmpty ?? false) ||
        hit.why?.field == SettingsMatchField.option;
    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (value != null && !valueInSubtitle)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Icon(opensList ? Icons.list : Icons.chevron_right),
      ],
    );
    return Semantics(
      label: <String>[entry.title, ?path, ?why?.text, ?value].join(', '),
      hint: l10n.settingsSearchOpensHint,
      excludeSemantics: true,
      button: true,
      onTap: onOpen,
      child: desktop
          ? DesktopListRow(
              title: entry.title,
              subtitleWidget: subtitle,
              trailing: trailing,
              onTap: onOpen,
            )
          : ListTile(
              title: Text(entry.title),
              subtitle: subtitle,
              trailing: trailing,
              onTap: onOpen,
            ),
    );
  }
}

/// The accent line under a result: the typed words of an intent or concept
/// hit ("Matched “too quiet”"), or the helper or option text that held them.
/// Title and breadcrumb hits are already on screen, so they get no line.
({String text, List<TextRange> ranges})? _whyLine(
  SettingsSearchWhy? why,
  AppLocalizations l10n,
) {
  if (why == null) return null;
  switch (why.field) {
    case SettingsMatchField.intent || SettingsMatchField.concept:
      final words = why.typed.join(' ');
      if (words.isEmpty) return null;
      final text = l10n.settingsSearchMatched(words);
      final start = text.indexOf(words);
      return (
        text: text,
        ranges: <TextRange>[TextRange(start: start, end: start + words.length)],
      );
    case SettingsMatchField.helper || SettingsMatchField.option:
      return (text: why.text, ranges: why.ranges);
    case SettingsMatchField.title || SettingsMatchField.path:
      return null;
  }
}

/// [text] with each of [ranges] in bold, over [base].
TextSpan _boldRuns(String text, List<TextRange> ranges, TextStyle base) {
  final sorted = <TextRange>[
    for (final r in ranges)
      if (r.isValid && r.end <= text.length && !r.isCollapsed) r,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final spans = <TextSpan>[];
  var at = 0;
  for (final r in sorted) {
    if (r.start < at) continue;
    if (r.start > at) spans.add(TextSpan(text: text.substring(at, r.start)));
    spans.add(
      TextSpan(
        text: text.substring(r.start, r.end),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
    at = r.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: base, children: spans);
}

/// The result's page path, two lines at most. When it would not fit, the
/// middle levels collapse to `first › … › last`: the first and last level
/// are never lost. [suffix] (a keyword or the value at large text) follows it.
class _Breadcrumb extends StatelessWidget {
  const new({required this.path, this.suffix});

  final String path;
  final String? suffix;

  static final _sep = RegExp(' [›‹] ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    String render(String p) => suffix == null ? p : '$p · $suffix';
    return LayoutBuilder(
      builder: (context, constraints) {
        bool exceeds(String text) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            maxLines: 2,
            textDirection: direction,
            textScaler: scaler,
          )..layout(maxWidth: constraints.maxWidth);
          final overflow = painter.didExceedMaxLines;
          painter.dispose();
          return overflow;
        }

        var shown = path;
        final levels = path.split(_sep);
        if (levels.length > 2 && exceeds(render(path))) {
          final sep = path.contains(' ‹ ') ? ' ‹ ' : ' › ';
          shown = '${levels.first}$sep…$sep${levels.last}';
        }
        // The value is never ellipsized: when it still does not fit after the
        // collapse it wraps onto its own line below the path.
        if (suffix != null && exceeds(render(shown))) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                shown,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
              Text(suffix!, style: style),
            ],
          );
        }
        return Text(
          render(shown),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      },
    );
  }
}

void _open(BuildContext context, WidgetRef ref, _SettingsEntry entry) {
  final page = entry.page;
  if (page == null) {
    NavService.openOnboardingReview(context, ref);
  } else {
    NavService.openSettingsPage(context, ref, page);
  }
}

class _SettingsEntry {
  const new({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.page,
    this.enabled = true,
    this.adornment,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// The Settings page this entry opens; null opens the onboarding review.
  final SettingsPage? page;
  final bool enabled;

  /// Shown before the chevron, for example a "New" tag.
  final Widget? adornment;

  Widget get trailing {
    const chevron = Icon(Icons.chevron_right);
    final tag = adornment;
    if (tag == null) return chevron;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[tag, const SizedBox(width: 8), chevron],
    );
  }
}
