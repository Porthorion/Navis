import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/presentation/desktop_shortcuts_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/search_text.dart';

/// One searchable Settings row. Each value names a widget wrapped in a
/// [SettingsSearchTarget] on its page, so a result can scroll to it.
///
/// State-dependent sub-options (OLED for Auto, night times, ReplayGain
/// sub-rows) are keywords of their always-visible parent, never entries, so a
/// target is always mounted.
enum SettingsSearchItem {
  serverConnection(SettingsPage.server),
  onlineServices(SettingsPage.integrations),
  queue(SettingsPage.playback),
  transitions(SettingsPage.playback),
  speedPitch(SettingsPage.playback),
  streamingQuality(SettingsPage.playback),
  replayGain(SettingsPage.playback),
  cachedPlayback(SettingsPage.playback),
  prefetchNext(SettingsPage.playback),
  lyrics(SettingsPage.playback),
  scrobbling(SettingsPage.integrations),
  syncMobileData(SettingsPage.sync),
  rollingCache(SettingsPage.cache),
  coverArtCache(SettingsPage.cache),
  resetCache(SettingsPage.cache),
  themeMode(SettingsPage.appearance, AppearancePage.colors),
  colorScheme(SettingsPage.appearance, AppearancePage.colors),
  artworkSize(SettingsPage.appearance, AppearancePage.layout),
  artistView(SettingsPage.appearance, AppearancePage.layout),
  nowPlayingLayout(SettingsPage.appearance, AppearancePage.layout),
  nowPlayingTitleAlign(SettingsPage.appearance, AppearancePage.layout),
  lyricsModeStyle(SettingsPage.appearance, AppearancePage.layout),
  miniPlayerStyle(SettingsPage.appearance, AppearancePage.layout),
  miniPlayerProgress(SettingsPage.appearance, AppearancePage.layout),
  miniPlayerArtShape(SettingsPage.appearance, AppearancePage.layout),
  performanceMode(SettingsPage.appearance),
  libraryPages(SettingsPage.interface),
  keepVersions(SettingsPage.interface),
  hapticsMaster(SettingsPage.haptics),
  hapticsPlayerGestures(SettingsPage.haptics),
  hapticsPlaybackButtons(SettingsPage.haptics),
  hapticsSliders(SettingsPage.haptics),
  hapticsSwitches(SettingsPage.haptics),
  hapticsLists(SettingsPage.haptics),
  hapticsLikes(SettingsPage.haptics),
  miniPlayer(SettingsPage.desktop),
  keepOnTop(SettingsPage.desktop),
  navbar(SettingsPage.desktop),
  sidePanelStyle(SettingsPage.desktop),
  keyboardShortcuts(SettingsPage.desktop),
  shortcutPlayPause(SettingsPage.shortcuts),
  shortcutPrevious(SettingsPage.shortcuts),
  shortcutNext(SettingsPage.shortcuts),
  shortcutDismiss(SettingsPage.shortcuts),
  changelog(SettingsPage.about),
  privacy(SettingsPage.about),
  reportBug(SettingsPage.about),
  licenses(SettingsPage.about),
  saveLogs(SettingsPage.about);

  new(this.page, [this.appearancePage]);

  final SettingsPage page;
  final AppearancePage? appearancePage;

  String get location => appearancePage?.location ?? page.location;

  /// The index-screen category this row belongs to; a row is searchable only
  /// while its category is listed there (so platform gating is shared).
  SettingsPage get category =>
      page == SettingsPage.shortcuts ? SettingsPage.desktop : page;

  /// Title, path and synonyms. Titles reuse the row's own strings, so a
  /// renamed row renames its result.
  ({String title, String path, String? keywords}) strings(AppLocalizations l) {
    String p(String page, [String? section]) =>
        section == null ? page : '$page › $section';
    final playback = l.settingsPlaybackTitle;
    final appearance = l.settingsAppearanceTitle;
    final desktop = l.desktopSettingsTitle;
    final shortcuts = l.settingsDesktopShortcutsTitle;
    final about = l.aboutTitle;
    final haptics = l.hapticsTitle;
    return switch (this) {
      serverConnection => (
        title: l.serverSettingsAddressesSection,
        path: l.settingsServerTitle,
        keywords: l.settingsSearchKeywordsServerConnection,
      ),
      onlineServices => (
        title: l.integrationsMasterTitle,
        path: l.integrationsTitle,
        keywords: l.settingsSearchKeywordsOnlineServices,
      ),
      queue => (
        title: l.playbackSettingsQueueSectionTitle,
        path: playback,
        keywords: null,
      ),
      transitions => (
        title: l.playbackSettingsTransitionsSectionTitle,
        path: playback,
        keywords: l.settingsSearchKeywordsTransitions,
      ),
      speedPitch => (
        title: l.playbackSpeedPitchTitle,
        path: playback,
        keywords: l.settingsSearchKeywordsSpeedPitch,
      ),
      streamingQuality => (
        title: l.playbackSettingsStreamingSectionTitle,
        path: playback,
        keywords: l.settingsSearchKeywordsStreamingQuality,
      ),
      replayGain => (
        title: l.playbackSettingsReplayGainModeLabel,
        path: p(playback, l.playbackSettingsVolumeSectionTitle),
        keywords: l.settingsSearchKeywordsReplayGain,
      ),
      cachedPlayback => (
        title: l.playbackSettingsCachedFirstTitle,
        path: playback,
        keywords: l.settingsSearchKeywordsCachedPlayback,
      ),
      prefetchNext => (
        title: l.playbackSettingsPrefetchNextTitle,
        path: playback,
        keywords: l.settingsSearchKeywordsPrefetchNext,
      ),
      lyrics => (
        title: l.playbackSettingsFullscreenLyricsTitle,
        path: p(playback, l.playbackSettingsLyricsSectionTitle),
        keywords: null,
      ),
      scrobbling => (
        title: l.playbackSettingsScrobbleTitle,
        path: p(l.integrationsTitle, l.integrationsGroupListeningHistory),
        keywords: l.settingsSearchKeywordsScrobbling,
      ),
      syncMobileData => (
        title: l.syncSettingsBackgroundUnmeteredOnlyLabel,
        path: l.settingsSyncTitle,
        keywords: l.settingsSearchKeywordsSyncMobileData,
      ),
      rollingCache => (
        title: l.cacheSettingsRollingSection,
        path: l.settingsCacheTitle,
        keywords: null,
      ),
      coverArtCache => (
        title: l.cacheSettingsCoverArtSection,
        path: l.settingsCacheTitle,
        keywords: l.settingsSearchKeywordsCoverArtCache,
      ),
      resetCache => (
        title: l.cacheSettingsResetSection,
        path: l.settingsCacheTitle,
        keywords: l.settingsSearchKeywordsResetCache,
      ),
      themeMode => (
        title: l.appearanceThemeModeLabel,
        path: p(
          p(appearance, l.appearanceColorsTitle),
          l.appearanceSectionTheme,
        ),
        keywords: l.settingsSearchKeywordsThemeMode,
      ),
      colorScheme => (
        title: l.appearanceColorSchemeLabel,
        path: p(
          p(appearance, l.appearanceColorsTitle),
          l.appearanceSectionColor,
        ),
        keywords: l.settingsSearchKeywordsColorScheme,
      ),
      artworkSize => (
        title: l.appearanceArtworkSizeLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsArtworkSize,
      ),
      artistView => (
        title: l.appearanceArtistViewModeLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: null,
      ),
      nowPlayingLayout => (
        title: l.appearanceNowPlayingLayoutLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsNowPlayingLayout,
      ),
      nowPlayingTitleAlign => (
        title: l.appearanceNowPlayingTitleAlign,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsNowPlayingTitleAlign,
      ),
      lyricsModeStyle => (
        title: l.appearanceLyricsModeStyleLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsLyricsModeStyle,
      ),
      miniPlayerStyle => (
        title: l.appearanceMiniPlayerStyleLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsMiniPlayerStyle,
      ),
      miniPlayerProgress => (
        title: l.appearanceMiniPlayerProgressLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsMiniPlayerProgress,
      ),
      miniPlayerArtShape => (
        title: l.appearanceMiniPlayerArtShapeLabel,
        path: p(appearance, l.appearanceLayoutTitle),
        keywords: l.settingsSearchKeywordsMiniPlayerArtShape,
      ),
      performanceMode => (
        title: l.performanceModeTitle,
        path: appearance,
        keywords: l.settingsSearchKeywordsPerformanceMode,
      ),
      libraryPages => (
        title: l.appearancePagesSectionLabel,
        path: l.settingsInterfaceTitle,
        keywords: l.settingsSearchKeywordsLibraryPages,
      ),
      keepVersions => (
        title: l.appearanceKeepTitleVersionLabel,
        path: p(l.settingsInterfaceTitle, l.interfaceSongTitlesHeading),
        keywords: l.settingsSearchKeywordsKeepVersions,
      ),
      hapticsMaster => (
        title: l.hapticsMasterTitle,
        path: haptics,
        keywords: l.settingsSearchKeywordsHapticsMaster,
      ),
      hapticsPlayerGestures => (
        title: l.hapticsPlayerGesturesTitle,
        path: haptics,
        keywords: null,
      ),
      hapticsPlaybackButtons => (
        title: l.hapticsPlaybackButtonsTitle,
        path: haptics,
        keywords: null,
      ),
      hapticsSliders => (
        title: l.hapticsSlidersAndRulersTitle,
        path: haptics,
        keywords: null,
      ),
      hapticsSwitches => (
        title: l.hapticsSwitchesAndSteppersTitle,
        path: haptics,
        keywords: null,
      ),
      hapticsLists => (
        title: l.hapticsListsAndMenusTitle,
        path: haptics,
        keywords: null,
      ),
      hapticsLikes => (
        title: l.hapticsLikesAndAlertsTitle,
        path: haptics,
        keywords: null,
      ),
      miniPlayer => (
        title: l.desktopMiniPlayerTitle,
        path: p(desktop, l.desktopSettingsWindowSection),
        keywords: l.settingsSearchKeywordsMiniPlayer,
      ),
      keepOnTop => (
        title: l.desktopMiniPlayerKeepOnTop,
        path: p(desktop, l.desktopSettingsWindowSection),
        keywords: l.settingsSearchKeywordsKeepOnTop,
      ),
      navbar => (
        title: l.desktopNavbarSectionLabel,
        path: desktop,
        keywords: l.settingsSearchKeywordsNavbar,
      ),
      sidePanelStyle => (
        title: l.desktopSidePanelSectionLabel,
        path: desktop,
        keywords: l.settingsSearchKeywordsSidePanelStyle,
      ),
      // The configurable shortcuts live behind this link row, so their labels
      // are its keywords.
      keyboardShortcuts => (
        title: shortcuts,
        path: desktop,
        keywords: configurableDesktopShortcutActions
            .map((action) => desktopShortcutActionTitle(action, l))
            .join(' '),
      ),
      shortcutPlayPause => (
        title: l.desktopShortcutsPlayPauseTitle,
        path: shortcuts,
        keywords: null,
      ),
      shortcutPrevious => (
        title: l.desktopShortcutsPreviousTrackTitle,
        path: shortcuts,
        keywords: null,
      ),
      shortcutNext => (
        title: l.desktopShortcutsNextTrackTitle,
        path: shortcuts,
        keywords: null,
      ),
      shortcutDismiss => (
        title: l.desktopShortcutsDismissOverlayTitle,
        path: shortcuts,
        keywords: null,
      ),
      changelog => (
        title: l.aboutChangelog,
        path: about,
        keywords: l.settingsSearchKeywordsChangelog,
      ),
      privacy => (
        title: l.privacyTitle,
        path: about,
        keywords: l.settingsSearchKeywordsPrivacy,
      ),
      reportBug => (
        title: l.aboutReportBug,
        path: about,
        keywords: l.settingsSearchKeywordsReportBug,
      ),
      licenses => (
        title: l.aboutLicenses,
        path: about,
        keywords: l.settingsSearchKeywordsLicenses,
      ),
      saveLogs => (
        title: l.aboutSaveRecentLogs,
        path: about,
        keywords: l.settingsSearchKeywordsSaveLogs,
      ),
    };
  }
}

/// Synonyms for a category (index-screen row), which has no
/// [SettingsSearchItem].
String? settingsCategoryKeywords(SettingsPage? page, AppLocalizations l) =>
    switch (page) {
      SettingsPage.appearance => l.settingsSearchKeywordsAppearance,
      SettingsPage.interface => l.settingsSearchKeywordsInterface,
      SettingsPage.cache => l.settingsSearchKeywordsCache,
      _ => null,
    };

/// [categories] (the index screen's listed rows) plus every row whose
/// category is among them, so platform gating is shared with the list.
/// [touchDock] is whether the Mini Player Style, Progress and Title Alignment
/// rows exist
/// (touch shells except compact-wide landscape); [desktop] is whether the
/// Lyrics Style row exists (the desktop runtime and touch tablets that can show
/// lyrics mode).
List<SettingsSearchEntry> settingsSearchEntries(
  List<SettingsSearchEntry> categories,
  AppLocalizations l, {
  bool touchDock = true,
  bool desktop = false,
}) => <SettingsSearchEntry>[
  ...categories,
  for (final item in SettingsSearchItem.values)
    if ((touchDock ||
            (item != SettingsSearchItem.miniPlayerStyle &&
                item != SettingsSearchItem.miniPlayerProgress &&
                item != SettingsSearchItem.nowPlayingTitleAlign)) &&
        (desktop || item != SettingsSearchItem.lyricsModeStyle))
      if (categories.where((c) => c.page == item.category).firstOrNull
          case final category?)
        SettingsSearchEntry(
          title: item.strings(l).title,
          icon: category.icon,
          item: item,
          path: item.strings(l).path,
          keywords: item.strings(l).keywords,
        ),
];

/// Whether the Mini Player Style row exists: every touch layout with a dock
/// card reads it (phone and tablet); the desktop shell and the compact-wide
/// landscape strip ignore the setting.
bool showsMiniPlayerStyleRow(BuildContext context) {
  final adaptive = resolveAdaptiveContextFor(context);
  return !adaptive.useDesktopShell && !adaptive.useCompactWideLandscape;
}

/// Whether the Lyrics Style row exists: the desktop runtime's Now Playing
/// stage and touch tablets that can turn to lyrics mode (N4) apply it. Not the
/// inverse of [showsMiniPlayerStyleRow], which is also false in the
/// compact-wide landscape layout.
bool showsLyricsModeStyleRow(BuildContext context) =>
    resolveAdaptiveContextFor(context).desktopRuntime ||
    touchLyricsModeDevice(MediaQuery.sizeOf(context));

/// A candidate result: a category ([item] null) or one row.
class SettingsSearchEntry {
  const new({
    required this.title,
    required this.icon,
    this.item,
    this.page,
    this.path,
    this.subtitle,
    this.keywords,
  });

  final String title;
  final IconData icon;
  final SettingsSearchItem? item;

  /// The page a category opens; null for rows and the onboarding review.
  final SettingsPage? page;

  /// Page › section of a row; scored. A category shows [subtitle] instead.
  final String? path;
  final String? subtitle;
  final String? keywords;
}

class SettingsSearchHit {
  const new(this.entry, this.score, {this.keyword, this.highlight});

  final SettingsSearchEntry entry;
  final int score;

  /// The synonym a keyword-only hit matched, shown after the path.
  final String? keyword;

  /// The typed run inside the title for a substring hit.
  final TextRange? highlight;
}

/// Entries matching [query], best first: title (+0), keywords (+8) and path
/// (+12) scored by [searchFieldScore]; categories before rows on equal
/// score, then the given order. Empty for a query with nothing searchable.
// ponytail: typos are the library's missing-letter fuzz only; transposed
// letters are not caught. Add edit distance if users ask.
List<SettingsSearchHit> searchSettings(
  String query,
  List<SettingsSearchEntry> entries,
) {
  final normalized = normalizeSearchText(query);
  if (normalized.isEmpty) return const <SettingsSearchHit>[];
  final tokens = normalized.split(' ');
  final hits = <SettingsSearchHit>[];
  for (final entry in entries) {
    final title = searchFieldScore(
      normalizeSearchText(entry.title),
      normalized,
      tokens,
    );
    final keywords = entry.keywords == null
        ? null
        : searchFieldScore(
            normalizeSearchText(entry.keywords!),
            normalized,
            tokens,
          );
    final path = entry.path == null
        ? null
        : searchFieldScore(
            normalizeSearchText(entry.path!),
            normalized,
            tokens,
          );
    final scores = <int>[
      ?title,
      ?keywords == null ? null : keywords + 8,
      ?path == null ? null : path + 12,
    ];
    if (scores.isEmpty) continue;
    final score = scores.reduce((a, b) => a < b ? a : b);
    final start = entry.title.toLowerCase().indexOf(query.trim().toLowerCase());
    hits.add(
      SettingsSearchHit(
        entry,
        score,
        keyword: title == null && path == null
            ? entry.keywords
                  ?.split(' ')
                  .where((k) => normalizeSearchText(k).contains(normalized))
                  .firstOrNull
            : null,
        highlight: title != null && start >= 0
            ? TextRange(start: start, end: start + query.trim().length)
            : null,
      ),
    );
  }
  final order = <SettingsSearchHit, int>{
    for (var i = 0; i < hits.length; i++) hits[i]: i,
  };
  hits.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    if (byScore != 0) return byScore;
    final aRow = a.entry.item == null ? 0 : 1;
    final bRow = b.entry.item == null ? 0 : 1;
    return aRow != bRow ? aRow - bRow : order[a]! - order[b]!;
  });
  return hits;
}

/// Hands the page's `focus` to its [SettingsSearchTarget]s, once: a row that
/// mounts again later (a lazy list, a revisit of the page) never re-fires.
class SettingsFocusScope extends StatefulWidget {
  const new({required this.focus, required this.child, super.key});

  final SettingsSearchItem? focus;
  final Widget child;

  @override
  State<SettingsFocusScope> createState() => _SettingsFocusScopeState();
}

class _SettingsFocusScopeState extends State<SettingsFocusScope> {
  bool _consumed = false;
  int _generation = 0;

  @override
  void didUpdateWidget(SettingsFocusScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The page stays open under a new `focus` (a search result shown in the
    // two-pane page): its targets are told, and the new one reveals.
    if (widget.focus != null && widget.focus != oldWidget.focus) {
      _consumed = false;
      _generation++;
    }
  }

  bool consume(SettingsSearchItem item) {
    if (_consumed || widget.focus != item) return false;
    return _consumed = true;
  }

  @override
  Widget build(BuildContext context) =>
      _ScopeMarker(state: this, generation: _generation, child: widget.child);
}

class _ScopeMarker extends InheritedWidget {
  const new({
    required this.state,
    required this.generation,
    required super.child,
  });

  final _SettingsFocusScopeState state;

  /// Changes when the page's `focus` does, to tell the targets under it.
  final int generation;

  @override
  bool updateShouldNotify(_ScopeMarker oldWidget) =>
      generation != oldWidget.generation;
}

/// Wraps one indexed row. When its page was opened on [item] it scrolls the
/// row into view and tints it for 2.5 s.
class SettingsSearchTarget extends StatefulWidget {
  const new({required this.item, required this.child, super.key});

  final SettingsSearchItem item;
  final Widget child;

  @override
  State<SettingsSearchTarget> createState() => _SettingsSearchTargetState();
}

class _SettingsSearchTargetState extends State<SettingsSearchTarget> {
  Timer? _timer;
  bool _lit = false;
  int? _seenGeneration;

  // Runs on mount, whenever the page gets a new `focus`, and for theme or
  // MediaQuery changes (those must not cut a live tint short).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final marker = context.dependOnInheritedWidgetOfExactType<_ScopeMarker>();
    final scope = marker?.state;
    final newFocus =
        _seenGeneration != null && marker?.generation != _seenGeneration;
    _seenGeneration = marker?.generation;
    if (scope == null || !scope.consume(widget.item)) {
      // The page's focus moved to another row: this one's tint ends now.
      if (newFocus) {
        _timer?.cancel();
        _lit = false;
      }
      return;
    }
    _lit = true;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _lit = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Under a pinned preview band the row lands just below it.
      final band = SectionPreviewBand.insetOf(context);
      final viewport = Scrollable.maybeOf(context)?.position.viewportDimension;
      Scrollable.ensureVisible(
        context,
        alignment: band > 0 && viewport != null && viewport > 0
            ? (band + NavisSpace.sm) / viewport
            : 0.02,
        duration: MotionPolicy.of(context).surface,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    // The tint is a Material (a ListTile asserts under a coloured
    // DecoratedBox) and the accent is painted over the row, so neither
    // shifts the layout.
    final motion = MotionPolicy.of(context).tint;
    return AnimatedContainer(
      duration: motion,
      foregroundDecoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(
            color: _lit ? primary : Colors.transparent,
            width: 3,
          ),
        ),
      ),
      child: Material(
        animationDuration: motion,
        color: _lit ? primary.withValues(alpha: 0.22) : Colors.transparent,
        child: widget.child,
      ),
    );
  }
}
