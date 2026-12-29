import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import 'package:audio_service/audio_service.dart' show AudioServiceShuffleMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueListenable, defaultTargetPlatform;
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsService;
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_pages.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/artist_links_line.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';
import 'package:navis/src/features/casting/presentation/cast_notices.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/star_button.dart'
    show kLikeBounceDuration, likeBounce;
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart'
    show settingsTwoPane;
import 'package:navis/src/features/settings/presentation/settings_scroll_provider.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart'
    show showsPlayerSeparationRow;
import 'package:navis/src/features/downloads/domain/download_failure_message.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/home_activity_scope.dart';
import 'package:navis/src/routing/library_section_navigation_scope.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/common_widgets/external_artwork_image.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/initial_server_sync_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/downloads/presentation/auto_download_starred_dispatch_provider.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_sidebar_row.dart';
import 'package:navis/src/features/player/data/desktop_transport_actions.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/scrub_lyric_line.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/playback_surface_presentation.dart';
import 'package:navis/src/features/player/presentation/personal_radio_notifier.dart';
import 'package:navis/src/features/player/presentation/mix_mode_reconciliation_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/recommendation_session_coordinator.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_sheet.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_lyrics_screen.dart';
import 'package:navis/src/features/casting/presentation/cast_aware_volume_slider.dart';
import 'package:navis/src/features/player/presentation/normal_playback_metadata_navigation.dart';
import 'package:navis/src/features/player/presentation/playback_seek_bar_style.dart';
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_panel.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart';
import 'package:navis/src/features/player/presentation/queue_screen.dart';
import 'package:navis/src/features/player/presentation/deferred_queue_restore_provider.dart';
import 'package:navis/src/features/player/presentation/macos_dock_menu_provider.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/features/player/presentation/listenbrainz_feedback_dispatch_provider.dart';
import 'package:navis/src/features/player/presentation/server_mix_seed_provider.dart';
import 'package:navis/src/features/player/presentation/smart_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/features/library/presentation/star_sync_dispatch_provider.dart';
import 'package:navis/src/features/library/presentation/artist_playback_controller.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/home/presentation/home_scroll_provider.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/playlists/presentation/create_playlist_dialog.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/search/presentation/quick_search_preview.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart'
    show downloadFolderProblemMessage;
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/routing/navigation_history_provider.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

part 'app_shell_support_widgets.dart';
part 'app_shell_quick_search_overlay.dart';
part 'app_shell_desktop_workspace.dart';
part 'app_shell_desktop_player_bar.dart';
part 'app_shell_queue_overlay.dart';
part 'app_shell_side_panel.dart';
part 'app_shell_navigation_widgets.dart';
part 'app_shell_mini_player.dart';
part 'app_shell_desktop_mini_player.dart';

class AppShell extends ConsumerStatefulWidget {
  const new({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

/// Desktop windows at least this wide (points) get the full 240 sidebar;
/// narrower ones always get the 72 icon rail.
const double _kDesktopFullSidebarFrom = 1100;

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  static const int _kQueueCoverArtPrefetchAheadCount = 6;
  bool _playbackRecoverySheetOpen = false;
  static const int _kQueueCoverArtPrefetchSizePx = kCoverArtStandardSize;
  static const int _kQueueCoverArtPrefetchDedupeCap = 320;
  final ValueNotifier<double> _playerSheetProgress = ValueNotifier<double>(0);

  /// Hide on Scroll: 0 bar shown, 1 hidden. Local UI state, not a provider;
  /// only paint follows it.
  late final AnimationController _navHide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );

  /// How far the merged object's player row is in (0 nav only, 1 playing): the
  /// player host writes it from its ticker, the object's surface, page slot,
  /// veil and notices read it. Seeded once from the first build.
  final ValueNotifier<double> _dockPresence = ValueNotifier<double>(0);
  bool _dockPresenceSeeded = false;

  /// Whether a vertical scroll may hide the bar (phone bar, setting on, no
  /// screen reader). Set by build, read by the scroll listener.
  bool _hideNavOnScroll = false;
  final ValueNotifier<String?> _nowPlayingArtworkFailedKey =
      ValueNotifier<String?>(null);

  /// Whether the last build used the bottom-navigation layout.
  bool _bottomNavLayoutActive = false;
  bool _compactWideLayoutActive = false;
  final AppNoticeController _appNoticeController = AppNoticeController();
  String? _lastCastDeviceId;
  final Set<String> _queueCoverArtPrefetchedKeys = <String>{};
  final ListQueue<String> _queueCoverArtPrefetchedOrder = ListQueue<String>();
  bool _sidePanelGuardScheduled = false;
  // The queue route was raised while the panel was not docked (below 1200 or
  // Floating): the overlay shows the persisted tab, so a hand-off to the
  // docked panel keeps it.
  bool _queueRoutedBelowDock = false;
  final GlobalKey<_QueueOverlayState> _queueOverlayKey =
      GlobalKey<_QueueOverlayState>();
  final FocusNode _shellFocusNode = FocusNode(debugLabel: 'appShellRoot');
  final FocusNode _desktopQueueToggleFocusNode = FocusNode(
    debugLabel: 'desktopQueueToggle',
  );
  final TextEditingController _quickSearchController = TextEditingController();
  final FocusNode _quickSearchFocusNode = FocusNode(
    debugLabel: 'desktopQuickSearch',
  );
  bool _didCheckBatteryOptimizationPrompt = false;
  GoRouter? _router;
  // The last Desktop View size; the hidden workspace keeps it in Mini Player.
  Size? _lastDesktopViewSize;
  bool Function()? _nowPlayingBackInterceptor;
  bool _compactWideInternalOverlayActive = false;
  VoidCallback? _compactWideQueueRequestHandler;
  String? _lastNowPlayingVisualPrewarmKey;
  String? _lastNowPlayingLyricsPrewarmSongId;
  FocusNode? _queueReturnFocusNode;
  FocusNode? _nowPlayingReturnFocusNode;
  bool _restoreQueueFocusOnDismiss = false;
  bool _desktopStageLyrics = false;
  bool _showQuickSearchOverlay = false;
  final GlobalKey _quickSearchOpenKey = GlobalKey();
  // What had focus when the quick search opened; Esc and click-outside
  // return to it.
  FocusNode? _quickSearchReturnFocus;
  Timer? _queueCoverArtPrefetchDebounce;
  int _queueCoverArtPrefetchToken = 0;
  bool _globalKeyHandlerInstalled = false;
  Future<void> Function(DesktopCommandAction)? _executeDesktopCommand;
  final ValueNotifier<int> _navExpandRequestNotifier = ValueNotifier<int>(0);
  // Whether the Library section links fit the sidebar; reported by the
  // sidebar after layout and read by the Library page.
  final ValueNotifier<bool> _librarySectionsFitSidebar = ValueNotifier<bool>(
    true,
  );
  // Cached so the global HardwareKeyboard handler can read it outside build().
  // `AdaptiveInputPolicyScope` is a *descendant* of this widget, so
  // `context.dependOnInheritedWidgetOfExactType` cannot see it — caching is
  // the only correct approach.
  AdaptiveInputPolicy? _cachedInputPolicy;
  Size? _lastReportedDesktopViewport;
  late final ProviderSubscription<AppNoticeDiagnosticsCommand?>
  _noticeDiagnosticsSubscription;

  // NOTE: We intentionally do NOT use WidgetsBindingObserver.didPopRoute()
  // for back-button handling. That observer fires BEFORE the Navigator
  // processes the event, which means it would consume back presses that
  // should dismiss higher-priority UI first. Instead we let Navigator-owned
  // routes (dialogs, bottom sheets, etc.) handle back normally and only apply
  // shell back behavior when this shell route is actually current.

  @override
  void initState() {
    super.initState();
    _noticeDiagnosticsSubscription = ref
        .listenManual<AppNoticeDiagnosticsCommand?>(
          appNoticeDiagnosticsProvider,
          (previous, next) {
            if (!mounted || next == null) {
              return;
            }
            _appNoticeController.show(message: next.message, level: next.level);
          },
          fireImmediately: true,
        );
  }

  void _handleSheetProgress(double value) {
    final clamped = value.clamp(0.0, 1.0);
    // Skip sub-pixel steps, but always take the end values: a settle ends
    // within 0.001 of 0, and dropping that last step left the nav bar hidden
    // after the sheet closed.
    if ((_playerSheetProgress.value - clamped).abs() > 0.001 ||
        clamped == 0 ||
        clamped == 1) {
      _playerSheetProgress.value = clamped;
    }
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_syncLibrarySectionFromLocation);
    _noticeDiagnosticsSubscription.close();
    _removeGlobalKeyHandler();
    _queueCoverArtPrefetchDebounce?.cancel();
    _quickSearchController.dispose();
    _quickSearchFocusNode.dispose();
    _shellFocusNode.dispose();
    _desktopQueueToggleFocusNode.dispose();
    _appNoticeController.dispose();
    _playerSheetProgress.dispose();
    _navHide.dispose();
    _dockPresence.dispose();
    _nowPlayingArtworkFailedKey.dispose();
    _navExpandRequestNotifier.dispose();
    _librarySectionsFitSidebar.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Global hardware-keyboard handler
  // ---------------------------------------------------------------------------

  void _installGlobalKeyHandler() {
    if (_globalKeyHandlerInstalled) return;
    HardwareKeyboard.instance.addHandler(_onGlobalKeyEvent);
    _globalKeyHandlerInstalled = true;
  }

  void _removeGlobalKeyHandler() {
    if (!_globalKeyHandlerInstalled) return;
    HardwareKeyboard.instance.removeHandler(_onGlobalKeyEvent);
    _globalKeyHandlerInstalled = false;
  }

  void _setNowPlayingBackInterceptor(
    bool Function()? handler, {
    bool Function()? release,
  }) {
    if (release == null || _nowPlayingBackInterceptor == release) {
      _nowPlayingBackInterceptor = handler;
    }
  }

  bool _dismissNowPlayingInternalOverlayIfExpanded() {
    if (!ref.read(playerSheetExpandedProvider)) {
      return false;
    }
    return _nowPlayingBackInterceptor?.call() ?? false;
  }

  /// Dismisses the top-most transient shell surface: quick search, then the
  /// queue, then a panel inside Now Playing.
  ///
  /// Back and Escape both start here so they close surfaces in the same
  /// order. Returns whether a surface consumed the request.
  bool _dismissTopShellSurface() {
    if (_showQuickSearchOverlay) {
      AppLogger.debug('[ACP_INPUT] dismiss top surface: quick-search');
      _closeQuickSearchOverlay();
      return true;
    }
    if (ref.read(queueOverlayVisibleProvider)) {
      final dismissing = _queueOverlayKey.currentState?.isDismissing ?? false;
      AppLogger.debug(
        '[ACP_INPUT] dismiss top surface: queue (dismissing=$dismissing)',
      );
      if (!dismissing) {
        _hideQueueWithAnimation();
      }
      return true;
    }
    if (_dismissNowPlayingInternalOverlayIfExpanded()) {
      AppLogger.debug('[ACP_INPUT] dismiss top surface: now-playing panel');
      return true;
    }
    return false;
  }

  /// Follows the Library location's `section` into [librarySectionProvider],
  /// so history, deep links and diagnostics select the section they name.
  ///
  /// Runs from the router's change notification, never during build. A
  /// Library location without a section keeps the current one.
  void _syncLibrarySectionFromLocation() {
    final router = _router;
    if (router == null || !mounted) {
      return;
    }
    // A new tab, page or pop shows the bar again.
    _setNavHidden(false);
    final section = NavService.librarySectionForLocation(router.state.uri);
    if (section != null && ref.read(librarySectionProvider) != section) {
      ref.read(librarySectionProvider.notifier).setSection(section);
    }
  }

  /// Hides or shows the bar; at once under reduced motion.
  void _setNavHidden(bool hidden) {
    final target = hidden ? 1.0 : 0.0;
    if (_navHide.value == target && !_navHide.isAnimating) return;
    if (MotionPolicy.of(context).reduceMotion) {
      _navHide.value = target;
    } else {
      _navHide.animateTo(target, curve: Curves.easeOutCubic);
    }
  }

  /// Vertical scrolling anywhere in the page hides the bar going down and
  /// shows it going up or at the top; shelves and other horizontal lists do
  /// nothing. Never consumes the notification.
  bool _onUserScroll(UserScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    // Reaching the top always passes a forward notice first, which shows the
    // bar; an idle notice leaves it as it is unless Hide on Scroll is off.
    switch (n.direction) {
      case ScrollDirection.reverse:
        _setNavHidden(_hideNavOnScroll);
      case ScrollDirection.forward:
        _setNavHidden(false);
      case ScrollDirection.idle:
        if (!_hideNavOnScroll) _setNavHidden(false);
    }
    return false;
  }

  /// Desktop commands that act on pages or shell panels.
  static const _pageCommands = <DesktopCommandAction>{
    DesktopCommandAction.focusSearch,
    DesktopCommandAction.openQuickSearch,
    DesktopCommandAction.toggleQueue,
    DesktopCommandAction.goHome,
    DesktopCommandAction.goLibrary,
    DesktopCommandAction.goSearch,
    DesktopCommandAction.goSettings,
    DesktopCommandAction.navigateBack,
    DesktopCommandAction.navigateForward,
  };

  /// The shell's system back handler, shared by every back entry point.
  ///
  /// Closes the top-most shell surface first, then defers to
  /// [NavService.handleSystemBack] for Now Playing, page pops, the Home tab
  /// and double-back exit.
  void _handleShellBack() {
    if (_dismissTopShellSurface()) {
      NavService.clearExitPrompt();
      return;
    }
    NavService.handleSystemBack(
      ref: ref,
      context: context,
      navigationShell: widget.navigationShell,
      noticeController: _appNoticeController,
    );
  }

  /// The single global key-event handler that replaces the previous
  /// `Shortcuts` / `Actions` / `onKeyEvent` widget-tree wiring.
  ///
  /// It fires regardless of which widget has focus, making shortcuts reliable
  /// across all views, dialogs, and overlays.
  bool _onGlobalKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!mounted) return false;

    final platform = Theme.of(context).platform;
    final policy = _cachedInputPolicy;
    final enableShortcuts = policy?.enableDesktopCommandShortcuts ?? false;
    final enableEsc = policy?.enableEscapeOverlayPriority ?? false;

    if (!enableShortcuts && !enableEsc) return false;

    final bindings = ref.read(desktopShortcutBindingsProvider);
    final action = matchAnyDesktopCommandForKeyEvent(
      event,
      platform,
      enableShortcuts: enableShortcuts,
      enableEscapeOverlay: enableEsc,
      shortcutBindings: bindings,
    );
    if (action == null) return false;

    // A filled field that clears itself on Escape (the settings search) keeps
    // the key; every other field still lets Escape reach the shell.
    if (action == DesktopCommandAction.toggleNowPlaying &&
        desktopFocusedTextInputClearsOnEscape()) {
      return false;
    }

    // Block transport commands when the user is typing in a text field.
    if (isTextSensitiveDesktopCommand(action) &&
        desktopCommandBlockedByTextInput()) {
      return false;
    }

    // Bare Space/arrows belong to a focused control or modal (button, slider,
    // dialog); modifier combos stay global.
    final keyboard = HardwareKeyboard.instance;
    final bare =
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed;
    if (bare &&
        isTextSensitiveDesktopCommand(action) &&
        desktopCommandBlockedByFocusedControl(
          shellFocusNode: _shellFocusNode,
        )) {
      return false;
    }

    // Block transport commands while the library type-to-filter overlay is
    // visible so that e.g. Space doesn't trigger play/pause mid-filter.
    if (isTextSensitiveDesktopCommand(action) &&
        ref.read(libraryTypeFilterActiveProvider)) {
      return false;
    }

    AppLogger.debug('[ACP_INPUT] global key handler matched ${action.name}');
    final executor = _executeDesktopCommand;
    if (executor == null) return false;
    unawaited(executor(action));
    return true;
  }

  void _scheduleQueueCoverArtPrefetch() {
    _queueCoverArtPrefetchDebounce?.cancel();
    final token = ++_queueCoverArtPrefetchToken;
    _queueCoverArtPrefetchDebounce = Timer(
      const Duration(milliseconds: 180),
      () {
        unawaited(_prefetchUpcomingQueueCoverArt(token: token));
      },
    );
  }

  Future<void> _prefetchUpcomingQueueCoverArt({required int token}) async {
    if (!mounted || token != _queueCoverArtPrefetchToken) {
      return;
    }

    final snapshot = ref.read(playerStateProvider);
    if (snapshot.isRadioMode || snapshot.queueSongIds.isEmpty) {
      return;
    }
    if (ref.read(networkTypeProvider) == NetworkType.cellular) {
      return;
    }

    if (ref.read(subsonicApiProvider) == null) {
      return;
    }

    final queueSongIds = snapshot.queueSongIds;
    final rawStartIndex = snapshot.currentIndex ?? 0;
    final startIndex = rawStartIndex < 0
        ? 0
        : (rawStartIndex >= queueSongIds.length
              ? queueSongIds.length - 1
              : rawStartIndex);
    final endExclusive = math.min(
      queueSongIds.length,
      startIndex + _kQueueCoverArtPrefetchAheadCount + 1,
    );
    if (endExclusive <= startIndex) {
      return;
    }

    final targetSongIds = queueSongIds
        .sublist(startIndex, endExclusive)
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    if (targetSongIds.isEmpty) {
      return;
    }

    final dao = ref.read(navisDatabaseProvider).libraryDao;
    final songs = await dao.getSongsByIds(targetSongIds);
    if (!mounted || token != _queueCoverArtPrefetchToken || songs.isEmpty) {
      return;
    }

    final cacheManager = ref.read(coverArtCacheManagerProvider);

    for (final song in songs) {
      if (!mounted || token != _queueCoverArtPrefetchToken) {
        return;
      }
      final coverArtId = (song.coverArt ?? '').trim();
      if (coverArtId.isEmpty) {
        continue;
      }
      final cacheKey = coverArtImageCacheKey(
        coverArtId,
        _kQueueCoverArtPrefetchSizePx,
      );
      if (_queueCoverArtPrefetchedKeys.contains(cacheKey)) {
        continue;
      }

      final existing = await cacheManager.getFileFromCache(cacheKey);
      if (existing != null) {
        _rememberPrefetchedQueueCoverArt(cacheKey);
        continue;
      }

      if (!mounted || token != _queueCoverArtPrefetchToken) {
        return;
      }
      final source = ref.read(sourceForProvider)(coverArtId);
      if (source == null) {
        continue;
      }
      final url = source
          .getCoverArtUrl(id: coverArtId, size: _kQueueCoverArtPrefetchSizePx)
          .toString();
      try {
        await cacheManager.downloadFile(url, key: cacheKey);
        _rememberPrefetchedQueueCoverArt(cacheKey);
      } on Object {
        // Best-effort warmup: ignore network/cache errors.
      }
    }
  }

  void _rememberPrefetchedQueueCoverArt(String cacheKey) {
    if (!_queueCoverArtPrefetchedKeys.add(cacheKey)) {
      return;
    }
    _queueCoverArtPrefetchedOrder.addLast(cacheKey);
    while (_queueCoverArtPrefetchedOrder.length >
        _kQueueCoverArtPrefetchDedupeCap) {
      final oldest = _queueCoverArtPrefetchedOrder.removeFirst();
      _queueCoverArtPrefetchedKeys.remove(oldest);
    }
  }

  /// The phone Now Playing body builds its What's Next queue sheet (it
  /// reports itself after the frame, never during build). The queue is the
  /// sheet's only while Now Playing is also open: a collapsed player (the
  /// diagnostics' queue-only open, keyboard) still gets the overlay.
  bool _npHostsQueue = false;

  /// Hands an upward drag on the expanded player to the Now Playing sheet.
  final _playerInnerDrag = PlayerSheetInnerDrag();

  /// Only the latest request applies: a sheet disposing (`false`) and its
  /// successor mounting (`true`) in one frame must not let the older one land
  /// after the newer and mount the overlay over a live sheet.
  int _npHostsRequest = 0;

  void _handleNpHostsQueueChanged(bool hosted) {
    if (!mounted) {
      return;
    }
    final request = ++_npHostsRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != _npHostsRequest || _npHostsQueue == hosted) {
        return;
      }
      setState(() => _npHostsQueue = hosted);
    });
  }

  void _handleCompactWideOverlayActiveChanged(bool active) {
    if (_compactWideInternalOverlayActive == active || !mounted) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _compactWideInternalOverlayActive == active) {
        return;
      }
      setState(() {
        _compactWideInternalOverlayActive = active;
      });
    });
  }

  // Keep the existing method and callback call contract for callers.
  // ignore: use_setters_to_change_properties
  void _handleCompactWideQueueRequestChanged(VoidCallback? handler) {
    _compactWideQueueRequestHandler = handler;
  }

  void _hideQueueWithAnimation() {
    AppLogger.debug('[ACP_INPUT] queue dismiss requested (animated)');
    _restoreQueueFocusOnDismiss = true;
    final overlayState = _queueOverlayKey.currentState;
    if (overlayState != null) {
      overlayState.dismissAnimated();
      return;
    }
    // The desktop panel below 1200 has no overlay state to animate the close
    // (and play its dragEnd), so the haptic plays here.
    if (ref.read(queueOverlayVisibleProvider)) {
      NavisHaptics.dragEnd(HapticCategory.playerGestures);
    }
    ref.read(playerOverlayStackProvider.notifier).hideQueue();
    _restoreQueueInvokerFocus();
    _restoreQueueFocusOnDismiss = false;
  }

  void _showQueueOverlay({
    required bool queueOnly,
    FocusNode? invokerFocusNode,
  }) {
    AppLogger.debug('[ACP_INPUT] queue show requested (queueOnly=$queueOnly)');
    _queueReturnFocusNode =
        invokerFocusNode ?? FocusManager.instance.primaryFocus;
    final overlay = ref.read(playerOverlayStackProvider.notifier);
    if (queueOnly) {
      overlay.showQueueOnly();
    } else {
      overlay.showQueue();
    }
  }

  /// Persists a side panel change. A failed write is logged and the panel
  /// stays as it is: nothing the user can act on.
  Future<void> _writeSidePanel(
    Future<void> Function(AppSettingsDao dao) write,
  ) async {
    try {
      await write(ref.read(navisDatabaseProvider).appSettingsDao);
    } on Object catch (error) {
      AppLogger.warning('[SIDE_PANEL] settings write failed: $error');
    }
  }

  /// The touch Now Playing queue button. The panel opens on Queue whichever
  /// tab was saved last, so the tab lands before the route is raised.
  Future<void> _showTouchQueue(bool writeQueueTabFirst) async {
    if (writeQueueTabFirst) {
      await _writeSidePanel((dao) => dao.updateDesktopSidePanel(tab: 'queue'));
    }
    if (mounted) {
      NavService.showQueue(context, ref);
    }
  }

  void _hideQueueImmediately({bool restoreFocus = false}) {
    AppLogger.debug(
      '[ACP_INPUT] queue dismiss requested (immediate, restoreFocus=$restoreFocus)',
    );
    ref.read(playerOverlayStackProvider.notifier).hideQueue();
    if (restoreFocus) {
      _restoreQueueInvokerFocus();
    }
    _restoreQueueFocusOnDismiss = false;
  }

  void _handleQueueOverlayDismissed() {
    AppLogger.debug('[ACP_INPUT] queue dismissed');
    ref.read(playerOverlayStackProvider.notifier).hideQueue();
    if (_restoreQueueFocusOnDismiss) {
      _restoreQueueInvokerFocus();
    } else {
      _requestShellFocus();
    }
    _restoreQueueFocusOnDismiss = false;
  }

  void _restoreQueueInvokerFocus() {
    final focusNode = _queueReturnFocusNode;
    _queueReturnFocusNode = null;
    if (focusNode == null || !focusNode.canRequestFocus) {
      _requestShellFocus();
      return;
    }
    _restoreFocusTo(focusNode);
  }

  // The opener may still be covered or excluded when this is called (the
  // rail's strip is while Now Playing is open), so only the post-frame check
  // counts.
  void _restoreFocusTo(FocusNode? focusNode) {
    if (focusNode == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !focusNode.canRequestFocus) {
        return;
      }
      focusNode.requestFocus();
    });
  }

  void _requestShellFocus() {
    if (!_shellFocusNode.canRequestFocus) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_shellFocusNode.canRequestFocus) {
        return;
      }
      _shellFocusNode.requestFocus();
    });
  }

  void _openQuickSearchOverlay() {
    final expanded = ref.read(playerSheetExpandedProvider);
    final queueVisible = ref.read(queueOverlayVisibleProvider);
    AppLogger.debug(
      '[ACP_INPUT] quickSearch open requested (alreadyOpen=$_showQuickSearchOverlay, expanded=$expanded, queue=$queueVisible)',
    );
    if (queueVisible) {
      _hideQueueImmediately();
    }
    if (_showQuickSearchOverlay) {
      setState(() {});
      _quickSearchFocusNode.requestFocus();
      return;
    }
    _quickSearchReturnFocus = FocusManager.instance.primaryFocus;
    setState(() {
      _showQuickSearchOverlay = true;
    });
    ref.read(quickSearchOverlayVisibleProvider.notifier).visible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_quickSearchFocusNode.canRequestFocus) {
        return;
      }
      _quickSearchFocusNode.requestFocus();
      final text = _quickSearchController.text;
      _quickSearchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.length,
      );
    });
  }

  /// Opens a quick-search row from the shell's own context (the overlay's is
  /// gone by the time a radio failure notice wants one), then closes the card.
  void _openQuickSearchHit(Object hit) {
    final openContext = _quickSearchOpenKey.currentContext;
    if (openContext != null) openQuickSearchHit(openContext, ref, hit);
    _closeQuickSearchOverlay(restoreFocus: false);
  }

  /// Closes the quick search. [restoreFocus] hands focus back to the node that
  /// had it before opening; a submit or an opened row moves on instead, so the
  /// shell takes focus.
  void _closeQuickSearchOverlay({bool restoreFocus = true}) {
    if (!_showQuickSearchOverlay) {
      return;
    }
    AppLogger.debug('[ACP_INPUT] quickSearch close requested');
    setState(() {
      _showQuickSearchOverlay = false;
    });
    ref.read(quickSearchOverlayVisibleProvider.notifier).visible = false;
    final returnTo = _quickSearchReturnFocus;
    _quickSearchReturnFocus = null;
    if (restoreFocus && returnTo != null && returnTo.context != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && returnTo.context != null && returnTo.canRequestFocus) {
          returnTo.requestFocus();
        }
      });
      return;
    }
    _requestShellFocus();
  }

  /// Desktop View presents Now Playing as the stage, which is the
  /// [PlayerOverlayRoute.nowPlaying] entry: navigation, Escape, back and
  /// playback teardown all close it through the stack.
  ///
  /// Closing never toggles: Escape reaches this twice (the global key handler
  /// and the stage's own shortcut), and a toggle would reopen it.
  void _closeDesktopStage() {
    _desktopStageLyrics = false;
    if (ref.read(desktopNowPlayingDiagnosticsProvider) != null) {
      ref.read(desktopNowPlayingDiagnosticsProvider.notifier).clear();
    }
    ref.read(playerOverlayStackProvider.notifier).collapse();
  }

  /// Opens the stage, on lyrics when [lyrics]; the flag is read when the
  /// stage mounts and reset by [_closeDesktopStage].
  void _openDesktopStage({bool lyrics = false}) {
    _desktopStageLyrics = lyrics;
    ref.read(playerOverlayStackProvider.notifier).expand();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (!identical(router, _router)) {
      _router?.routerDelegate.removeListener(_syncLibrarySectionFromLocation);
      _router = router;
      router?.routerDelegate.addListener(_syncLibrarySectionFromLocation);
    }
    if (_didCheckBatteryOptimizationPrompt) {
      return;
    }
    _didCheckBatteryOptimizationPrompt = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_maybePromptForBatteryOptimization());
    });
  }

  String _playbackErrorMessage(
    AppLocalizations l10n,
    PlaybackActionError error,
  ) {
    final e = error.error;
    if (e is PlaybackUnavailableException) {
      return switch (e.reason) {
        PlaybackUnavailableReason.initializing =>
          l10n.playbackUnavailableInitializing,
        PlaybackUnavailableReason.startupFailed =>
          l10n.playbackUnavailableStartupFailed,
        PlaybackUnavailableReason.unavailable =>
          l10n.playbackUnavailableGeneric,
      };
    }
    if (e is PlaybackSourceUnavailableException) {
      return l10n.playbackUnavailableSource;
    }
    if (e is PlaybackSelectionDroppedException) {
      final title = e.title;
      return title == null
          ? l10n.playbackActionFailed
          : l10n.playbackSongDidNotStart(title);
    }
    return l10n.playbackActionFailed;
  }

  void _showPlaybackRecoverySheet() {
    if (_playbackRecoverySheetOpen || !mounted) {
      return;
    }
    _playbackRecoverySheetOpen = true;
    unawaited(
      showPlaybackRecoverySheet(context).whenComplete(() {
        if (mounted) {
          _playbackRecoverySheetOpen = false;
        }
      }),
    );
  }

  Future<void> _maybePromptForBatteryOptimization() async {
    final serverConfig = ref.read(serverConfigStateProvider).asData?.value;
    if (serverConfig == null || ref.read(syncIntervalMinutesProvider) <= 0) {
      return;
    }
    // AAOS car displays use a different system model — battery optimization
    // settings don't apply and the sheet can't render correctly at car-screen
    // aspect ratios, so skip entirely.
    if (resolveAdaptiveContext(
      desktopRuntime: ref.read(desktopPresentationRuntimeProvider),
      viewportSize: MediaQuery.sizeOf(context),
      safePadding: MediaQuery.viewPaddingOf(context),
    ).useCompactWideLandscape) {
      return;
    }
    final service = ref.read(batteryOptimizationServiceProvider);
    if (await service.isPromptSnoozed() || !mounted) return;
    final shouldPrompt = await service.shouldPromptDisableBatteryOptimization();
    if (!mounted || !shouldPrompt) {
      return;
    }
    await showBatteryOptimizationSheet(
      context,
      onOpenSettings: service.openDisableBatteryOptimizationSettings,
      onSnooze: service.snoozePrompt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final initialSyncWarning = ref.watch(initialSyncCompletionWarningProvider);
    if (initialSyncWarning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !ref.read(initialSyncCompletionWarningProvider)) {
          return;
        }
        _appNoticeController.show(
          message: l10n.initialSyncCompletedWithWarnings,
          level: AppNoticeLevel.info,
        );
        ref.read(initialSyncCompletionWarningProvider.notifier).consume();
      });
    }
    // Keep the sync controller alive without rebuilding the shell on each of
    // its progress updates.
    ref.listen(librarySyncControllerProvider, (_, _) {});
    // Start the download service at launch, so downloads interrupted by a
    // crash or a closed app resume (and their partial files are removed)
    // without the user opening a download feature first.
    ref.listen(downloadServiceProvider, (_, _) {});
    ref.listen(downloadFolderNoticeProvider, (_, next) {
      final problem = next.asData?.value;
      if (problem == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _appNoticeController.show(
            message: downloadFolderProblemMessage(
              AppLocalizations.of(context)!,
              problem,
            ),
            level: AppNoticeLevel.error,
            // The hold banner with the way out lives on Settings > Downloads.
            actionLabel: AppLocalizations.of(context)!
                .downloadsFolderHoldOpenAction,
            onAction: () {
              if (!mounted) return;
              NavService.openSettingsPage(context, ref, SettingsPage.downloads);
            },
          );
        }
      });
    });
    ref.listen(downloadNoticeProvider, (_, next) {
      final event = next.asData?.value;
      if (event == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final l10n = AppLocalizations.of(context)!;
        final failure = event.failure;
        if (event.completed > 0) {
          _appNoticeController.show(
            message: l10n.downloadsNoticeComplete(event.completed),
            level: AppNoticeLevel.success,
            category: AppNoticeCategory.downloadComplete,
          );
        } else {
          _appNoticeController.show(
            message: downloadFailureMessage(l10n, failure),
            level: AppNoticeLevel.error,
            category: AppNoticeCategory.downloadFailed,
            actionLabel: l10n.downloadsNoticeViewAction,
            onAction: () {
              if (mounted) NavService.openDownloadsManager(context, ref);
            },
          );
        }
      });
    });
    // A retried or removed download leaves nothing to report. Only the change
    // from some failed rows to none counts: a failure event can arrive before
    // its row does.
    ref.listen(
      downloadQueueProvider.select(
        (queue) =>
            queue.value?.any((item) => item.status == DownloadStatus.failed),
      ),
      (previous, next) {
        if (previous != true || next != false) return;
        // After the frame, like the listener above, so the two keep order.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _appNoticeController.dismissCategory(
              AppNoticeCategory.downloadFailed,
            );
          }
        });
      },
    );
    ref.watch(scrobbleDispatchControllerProvider);
    ref.watch(listenBrainzFeedbackDispatchControllerProvider);
    ref.watch(starSyncDispatchControllerProvider);
    ref.watch(autoDownloadStarredDispatchControllerProvider);
    ref.watch(mixModeReconciliationProvider);
    ref.watch(artistQueueDropRetentionProvider);
    ref.watch(artistTopTrackMatchSyncBridgeProvider);
    ref.watch(deferredQueueRestoreControllerProvider);
    ref.watch(macosDockMenuProvider);

    // Wire the preferred-mix-mode callbacks for Android Auto More-tab actions
    // (Instant Mix / Instant Radio). Registered here because app_shell has
    // access to both the handler and the mix-mode providers, avoiding a
    // circular import in app_providers.dart.
    void registerPreferredMixCallback(NavisPlaybackHandler? handler) {
      if (handler == null) return;

      // Instant Radio: always activate (never toggle).
      handler.registerPreferredMixCallback((seedSongId) async {
        await activatePreferredMixModeFromContainer(
          ref.container,
          seedSongId: seedSongId,
        );
        if (ref.container.read(recommendationSessionProvider).insertedCount ==
            0) {
          throw StateError('Instant Mix did not insert playable tracks.');
        }
      });

      // Instant Mix: toggle like the in-app player button.
      handler.registerPreferredMixToggleCallback(
        (seedSongId) => togglePreferredMixModeFromContainer(
          ref.container,
          seedSongId: seedSongId,
        ),
      );
    }

    registerPreferredMixCallback(ref.read(audioHandlerProvider));
    ref.listen<NavisPlaybackHandler?>(
      audioHandlerProvider,
      (prev, next) => registerPreferredMixCallback(next),
    );

    // Global Instant Mix error notifications (shown on any screen). Starting
    // is silent: the queue and the mix button show it.
    ref.listen<InstantMixState>(instantMixProvider, (prev, next) {
      if (!mounted) return;
      if (next.error != null && next.error != prev?.error) {
        final msg = next.error == InstantMixError.unsupported
            ? l10n.nowPlayingInstantMixUnsupported
            : l10n.nowPlayingInstantMixError;
        _appNoticeController.show(message: msg, level: AppNoticeLevel.error);
        ref.read(instantMixProvider.notifier).clearError();
      }
    });

    // The cast events a person sees (flag off: no listener at all).
    if (ref.watch(castingEnabledProvider)) {
      ref.listen(castSessionProvider.select((s) => s.device?.id), (_, id) {
        if (id != null) _lastCastDeviceId = id;
      });
      ref.listen(castNoticesProvider, (_, next) {
        final notice = next.asData?.value;
        if (!mounted || notice == null) return;
        showCastNotice(
          context: context,
          ref: ref,
          notices: _appNoticeController,
          notice: notice,
          lastDeviceId: _lastCastDeviceId,
        );
      });
    }

    ref.listen<PersonalRadioState>(personalRadioProvider, (previous, next) {
      if (!mounted || !next.active || !(previous?.active ?? false)) return;
      if (next.source != previous?.source && next.source != null) {
        _appNoticeController.show(
          message: l10n.instantRadioFallback,
          level: AppNoticeLevel.info,
        );
      }
    });

    // Global Same Vibes error notifications. Starting and stopping are silent:
    // the mix button shows the state.
    ref.listen<SameVibesState>(sameVibesProvider, (prev, next) {
      if (!mounted) return;
      if (!ref.read(preferredMixModeProvider).isSameVibes) {
        return;
      }
      if (next.error != null && next.error != prev?.error) {
        final msg = switch (next.error!) {
          SameVibesError.unsupported => l10n.nowPlayingSameVibesUnsupported,
          SameVibesError.invalidKey => l10n.sameVibesInvalidKey,
          SameVibesError.rateLimited => l10n.sameVibesRateLimited,
          SameVibesError.networkError => l10n.nowPlayingSameVibesError,
        };
        final rejectedKey = next.error == SameVibesError.invalidKey;
        _appNoticeController.show(
          message: msg,
          level: AppNoticeLevel.error,
          // A rejected Last.fm key can only be fixed in Integrations.
          actionLabel: rejectedKey ? l10n.privacyOpenIntegrations : null,
          onAction: rejectedKey
              ? () {
                  if (!mounted) return;
                  NavService.openSettingsPage(
                    context,
                    ref,
                    SettingsPage.integrations,
                  );
                }
              : null,
        );
        ref.read(sameVibesProvider.notifier).clearError();
      }
    });
    // Global Radio stream error snackbar.
    ref.listen<AsyncValue<Object>>(radioStreamErrorProvider, (prev, next) {
      if (!mounted) return;
      if (next.hasValue && next.value != prev?.value) {
        _appNoticeController.show(
          message: l10n.radioStreamUnavailable,
          level: AppNoticeLevel.error,
        );
      }
    });
    // Global playback-action error snackbar (fire-and-forget queue actions).
    ref.listen<AsyncValue<PlaybackActionError>>(playbackActionErrorProvider, (
      prev,
      next,
    ) {
      if (!mounted) return;
      final error = next.asData?.value;
      if (error == null) return;
      final unavailable = error.error;
      if (unavailable is PlaybackUnavailableException &&
          (unavailable.reason == PlaybackUnavailableReason.initializing ||
              unavailable.reason == PlaybackUnavailableReason.startupFailed)) {
        _showPlaybackRecoverySheet();
        return;
      }
      _appNoticeController.show(
        message: _playbackErrorMessage(l10n, error),
        level: AppNoticeLevel.error,
      );
    });
    ref.listen<AsyncValue<PlaybackSelectionDroppedException>>(
      playbackSelectionStalledProvider,
      (prev, next) {
        final stalled = next.asData?.value;
        if (!mounted || stalled == null) return;
        _appNoticeController.show(
          message: _playbackErrorMessage(
            l10n,
            PlaybackActionError(error: stalled),
          ),
          level: AppNoticeLevel.error,
        );
      },
    );
    ref.listen<bool>(
      playerStateProvider.select((snapshot) => snapshot.hasActivePlayback),
      (previous, next) {
        if (!next) {
          _queueCoverArtPrefetchDebounce?.cancel();
          _playerSheetProgress.value = 0;
          ref.read(playerOverlayStackProvider.notifier).clear();
          _compactWideInternalOverlayActive = false;
          _compactWideQueueRequestHandler = null;
          NavService.clearExitPrompt();
        }
      },
    );
    ref.listen<(List<String>, int?, bool)>(
      playerStateProvider.select(
        (snapshot) => (
          snapshot.queueSongIds,
          snapshot.currentIndex,
          snapshot.isRadioMode,
        ),
      ),
      (previous, next) {
        if (!mounted) return;
        final queueSongIds = next.$1;
        final isRadioMode = next.$3;
        if (isRadioMode || queueSongIds.isEmpty) {
          _queueCoverArtPrefetchDebounce?.cancel();
          return;
        }
        _scheduleQueueCoverArtPrefetch();
      },
    );
    final isAuthenticated =
        ref.watch(serverConfigStateProvider).asData?.value != null;
    // Going offline is announced for screen readers; coming back is a quiet
    // notice. The glyphs themselves live in the headers and the sidebar.
    ref.listen(serverReachabilityControllerProvider.select((s) => s.status), (
      previous,
      next,
    ) {
      if (!isAuthenticated || !mounted) return;
      final l10n = AppLocalizations.of(context)!;
      if (next == ServerReachabilityStatus.offline) {
        unawaited(
          SemanticsService.sendAnnouncement(
            View.of(context),
            l10n.serverOfflineChip,
            Directionality.of(context),
          ),
        );
      } else if (next == ServerReachabilityStatus.online &&
          previous == ServerReachabilityStatus.offline) {
        // A muted pill is announced for screen readers instead.
        if (_appNoticeController.muted.contains(AppNoticeCategory.backOnline)) {
          unawaited(
            SemanticsService.sendAnnouncement(
              View.of(context),
              l10n.serverBackOnline,
              Directionality.of(context),
            ),
          );
        } else {
          _appNoticeController.show(
            message: l10n.serverBackOnline,
            level: AppNoticeLevel.success,
            duration: const Duration(seconds: 3),
            category: AppNoticeCategory.backOnline,
          );
        }
      }
    });
    // The one choke point for muted categories; a plain field, not a provider.
    _appNoticeController.muted = AppSettingsModel.mutedNoticesFromStored(
      ref.watch(
        appSettingsProvider.select(
          (s) => AppSettingsModel.mutedNoticesToStored(
            s.asData?.value.mutedNotices ??
                const AppSettingsModel.defaults().mutedNotices,
          ),
        ),
      ),
    );
    // Queue-only changes (songs merged or released while an artist loads)
    // must not rebuild the whole shell; nothing here renders the queue.
    final playback = ref
        .watch(playerStateProvider.select(_ShellPlayback.new))
        .snapshot;
    final currentSongId = playback.currentSongId;
    final currentSongAsync = currentSongId == null
        ? const AsyncValue.data(null)
        : ref.watch(songByIdProvider(currentSongId));
    final currentMediaItem = ref.watch(currentMediaItemProvider).asData?.value;
    final songTitle = playback.isRadioMode
        ? (playback.radioStation!.nowPlayingTitle ??
              playback.radioStation!.stationName)
        : (currentSongAsync.asData?.value?.title ?? currentMediaItem?.title);
    final songArtist = playback.isRadioMode
        ? (playback.radioStation!.nowPlayingArtist ??
              playback.radioStation!.stationName)
        : (currentSongAsync.asData?.value?.artistName ??
              currentMediaItem?.artist);
    final songArtists = playback.isRadioMode
        ? null
        : currentSongAsync.asData?.value?.artists;
    // For the small players, which show the artists as one plain line.
    final songArtistText = songArtistLine(songArtists, songArtist);
    final artistId = playback.isRadioMode
        ? null
        : currentSongAsync.asData?.value?.artistId;
    final albumId = playback.isRadioMode
        ? null
        : currentSongAsync.asData?.value?.albumId;
    final coverArtId = playback.isRadioMode
        ? null
        : currentSongAsync.asData?.value?.coverArt;
    final coverArtUrl = playback.isRadioMode
        ? null
        : currentMediaItem?.artUri?.toString();
    final isExternalSource =
        !playback.isRadioMode &&
        (currentSongAsync.asData?.value?.isExternal ?? false);
    final nowPlayingArtUrl = playback.isRadioMode
        ? playback.radioStation?.nowPlayingArtUrl
        : coverArtUrl;
    final showPlayer = playback.hasActivePlayback;
    final isExpanded = ref.watch(playerSheetExpandedProvider);
    final showQueueOverlay = ref.watch(queueOverlayVisibleProvider);
    final npOwnsQueue = _npHostsQueue && isExpanded;
    final visibleLibrarySections = ref.watch(visibleLibrarySectionsProvider);
    final selectedLibrarySection = ref.watch(librarySectionProvider);
    // The remembered section is highlighted only on the Library page itself;
    // on an album or artist under Library only Library is selected.
    final highlightedLibrarySection =
        GoRouter.of(context).state.uri.path == AppRoutes.library
        ? selectedLibrarySection
        : null;
    final hasPlayerOverlay = ref.watch(
      playerOverlayStackProvider.select((stack) => stack.isNotEmpty),
    );
    final navigationShell = widget.navigationShell;
    // Every branch is a visible destination, in branch order.
    final visibleBranchIndices = <int>[
      for (final branch in ShellBranch.values) branch.index,
    ];
    final selectedVisibleIndex = visibleBranchIndices.indexOf(
      navigationShell.currentIndex,
    );
    final selectedIndex = selectedVisibleIndex >= 0 ? selectedVisibleIndex : 0;
    final mediaSize = MediaQuery.sizeOf(context);
    final desktopRuntime = ref.watch(desktopPresentationRuntimeProvider);
    final desktopNowPlayingDiagnosticsOverride = ref.watch(
      desktopNowPlayingDiagnosticsProvider,
    );
    final showDesktopStage = desktopNowPlayingDiagnosticsOverride ?? isExpanded;
    final mediaPadding = MediaQuery.paddingOf(context);
    final mediaViewPadding = MediaQuery.viewPaddingOf(context);
    final adaptiveContext = resolveAdaptiveContext(
      desktopRuntime: desktopRuntime,
      viewportSize: mediaSize,
      safePadding: mediaViewPadding,
    );
    final adaptiveInputPolicy = resolveAdaptiveInputPolicy(
      adaptiveContext: adaptiveContext,
    );
    // Watch shortcut bindings so that the global key handler (which reads them
    // via ref.read) always operates on the latest values after a rebuild.
    ref.watch(desktopShortcutBindingsProvider);
    final screenWidth = mediaSize.width;
    final screenHeight = mediaSize.height;
    final safeHorizontalWidth =
        (screenWidth - mediaPadding.left - mediaPadding.right).clamp(
          0.0,
          double.infinity,
        );
    final isPhoneFormFactor = adaptiveContext.isPhoneFormFactor;
    final useDesktopShell = adaptiveContext.useDesktopShell;
    final useCompactWideLandscape = adaptiveContext.useCompactWideLandscape;
    final useStandardRailNavigation = adaptiveContext.useStandardRailNavigation;
    final useRailNavigation = adaptiveContext.useRailNavigation;
    // N0: on the rail layout Now Playing is a window-level page over the rail
    // (the phone sheet's counterpart), so the rail below it is covered.
    final railNowPlayingHost =
        useRailNavigation && !useCompactWideLandscape && showPlayer;
    final railCovered = railNowPlayingHost && isExpanded;
    // S4: on a wide landscape tablet the queue docks as a Queue . Info panel
    // beside the full-window Now Playing instead of floating over it.
    final touchSidePanel = railNowPlayingHost && touchSidePanelFits(mediaSize);
    final touchPanelOpen = touchSidePanel && isExpanded && showQueueOverlay;
    // The bottom-nav shell with the bar replaced by a pill in a side strip.
    final useSideStripNav =
        adaptiveContext.adaptiveShellMode == AdaptiveShellMode.sideStripNav;
    final (onRight: stripOnRight, inset: sideStripInset) = sideStripOf(
      mediaViewPadding,
    );
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final bottomNavLayout = !useDesktopShell && !useRailNavigation;
    if (bottomNavLayout && !_bottomNavLayoutActive) {
      // The sheet mounts with this layout and reports its start value only
      // after the frame, so seed it: the bar must not flash over an open
      // player for one frame (or hide for one over a closed one). Nothing
      // listens yet: the bar's reveal mounts with this layout, so this does
      // not mark anything dirty during build.
      _playerSheetProgress.value = showPlayer && isExpanded ? 1 : 0;
    }
    _bottomNavLayoutActive = bottomNavLayout;
    if (useCompactWideLandscape && !_compactWideLayoutActive) {
      // Same seed for the compact-wide pane: no one-frame opaque rail when
      // the sheet mounts already expanded.
      _playerSheetProgress.value = showPlayer && isExpanded ? 1 : 0;
    }
    _compactWideLayoutActive = useCompactWideLandscape;
    final isMiniPlayerMode =
        desktopRuntime &&
        ref.watch(
          desktopWindowControllerProvider.select((c) => c.isMiniPlayerMode),
        );
    if (useDesktopShell && !isMiniPlayerMode) {
      _lastDesktopViewSize = mediaSize;
    }
    // Entering Mini Player closes the stage: the transition has begun (the
    // gate's button, the stage's or the bar's button, the menu) or the mode
    // has flipped. Cancelling the resize gate never starts one. Listeners
    // run on the controller's notification, never during build.
    if (desktopRuntime) {
      ref.listen<bool>(
        desktopWindowControllerProvider.select(
          (c) => c.isMiniPlayerMode || c.isApplyingMode,
        ),
        (previous, next) {
          if (next && previous != true) {
            _closeDesktopStage();
          }
        },
      );
    }
    // Hand keyboard focus back to what opened Now Playing once it collapses.
    // Touch users and text fields are never restored: the recording is
    // cleared whenever the guard fails, so a stale node can't come back.
    if (!desktopRuntime) {
      ref.listen<bool>(playerSheetExpandedProvider, (previous, expanded) {
        if (expanded) {
          _nowPlayingReturnFocusNode =
              FocusManager.instance.highlightMode ==
                      FocusHighlightMode.traditional &&
                  !desktopCommandBlockedByTextInput()
              ? FocusManager.instance.primaryFocus
              : null;
        } else {
          final focusNode = _nowPlayingReturnFocusNode;
          _nowPlayingReturnFocusNode = null;
          _restoreFocusTo(focusNode);
        }
      });
    }
    final (open: sidePanelOpen, tab: sidePanelTab, style: sidePanelStyle) = ref
        .watch(
          appSettingsProvider.select((s) {
            final v = s.asData?.value;
            return (
              open: v?.desktopSidePanelOpen ?? false,
              tab: v?.desktopSidePanelTab ?? 'queue',
              style: v?.desktopSidePanelStyle ?? 'docked',
            );
          }),
        );
    // S4: with style Docked, from 1200 px the desktop Queue · Info panel docks
    // beside the page, driven by the persisted settings alone (never the queue
    // route). Below that, or with style Floating, it is the queue route's
    // overlay.
    final dockSidePanel =
        useDesktopShell &&
        desktopSidePanelDocks(width: mediaSize.width, style: sidePanelStyle) &&
        !isMiniPlayerMode;
    if (!showQueueOverlay) {
      _queueRoutedBelowDock = false;
    } else if (!dockSidePanel) {
      _queueRoutedBelowDock = true;
    }
    // A queue route at 1200+ is docked in this same frame (the guard below
    // persists it): the overlay's tab if it was raised below 1200, else Queue.
    final routedDockTab = dockSidePanel && showPlayer && showQueueOverlay
        ? (_queueRoutedBelowDock ? sidePanelTab : 'queue')
        : null;
    final dockedSidePanelTab =
        routedDockTab ??
        (dockSidePanel && showPlayer && sidePanelOpen ? sidePanelTab : null);
    final shownSidePanelTab =
        dockedSidePanelTab ??
        (useDesktopShell && !dockSidePanel && showQueueOverlay
            ? sidePanelTab
            : null);
    if (dockSidePanel && showQueueOverlay && !_sidePanelGuardScheduled) {
      // Any caller that raises the queue route at 1200+ (a widened window,
      // diagnostics) ends up docked instead of in an overlay.
      _sidePanelGuardScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sidePanelGuardScheduled = false;
        if (!mounted) {
          return;
        }
        // Re-read: the window may have settled below 1200, or the style
        // flipped to Floating, since this build.
        final size = MediaQuery.sizeOf(context);
        final stillDocked =
            resolveAdaptiveContext(
              desktopRuntime: desktopRuntime,
              viewportSize: size,
              safePadding: MediaQuery.viewPaddingOf(context),
            ).useDesktopShell &&
            desktopSidePanelDocks(
              width: size.width,
              style:
                  ref
                      .read(appSettingsProvider)
                      .asData
                      ?.value
                      .desktopSidePanelStyle ??
                  'docked',
            ) &&
            !(desktopRuntime &&
                ref.read(desktopWindowControllerProvider).isMiniPlayerMode);
        if (!stillDocked || !ref.read(queueOverlayVisibleProvider)) {
          return;
        }
        _hideQueueImmediately(restoreFocus: true);
        if (ref.read(playerStateProvider).hasActivePlayback) {
          unawaited(
            _writeSidePanel(
              (dao) => dao.updateDesktopSidePanel(
                open: true,
                tab: _queueRoutedBelowDock ? null : 'queue',
              ),
            ),
          );
        }
      });
    }
    // The touch rail (touch, standard rail, not a phone form factor) is the
    // fixed 80 px _TouchRail; it ignores the desktop navbar style. Phone-form-
    // factor and compact-wide rails keep their own fixed widths and tiles.
    final useTabletRailStyle = useStandardRailNavigation && !isPhoneFormFactor;
    final configuredNavbarStyle = desktopRuntime
        ? ref.watch(desktopNavbarStyleProvider)
        : 'comfortable';
    // Desktop windows narrower than 1100 points always show the 72 point icon
    // rail, whatever the style: a shell-local gate, so DesktopLayoutClass (and
    // the pages that read it) keep their own thresholds. A tablet in Split
    // View keeps the style the user chose.
    final navbarStyle = desktopRuntime && screenWidth < _kDesktopFullSidebarFrom
        ? 'icons'
        : configuredNavbarStyle;
    final navbarAutohide =
        desktopRuntime && ref.watch(desktopNavbarAutohideProvider);
    final desktopSidebarWidth = navbarStyle == 'icons' ? 72.0 : 240.0;
    if (desktopRuntime && _lastReportedDesktopViewport != mediaSize) {
      _lastReportedDesktopViewport = mediaSize;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(desktopWindowControllerProvider).updateViewportSize(mediaSize);
      });
    }
    final desktopWindowTransition = desktopRuntime
        ? ref.watch(
            desktopWindowControllerProvider.select(
              (controller) => controller.transitionRequest,
            ),
          )
        : null;
    final miniPlayerBelowMinimum =
        desktopRuntime && isMiniPlayerMode && !supportsMiniPlayer(mediaSize);
    final desktopWindowModeInvalid =
        desktopRuntime &&
        (isMiniPlayerMode
            ? supportsDesktopView(mediaSize)
            : !supportsDesktopView(mediaSize));
    final compactWideSystemInset =
        (mediaPadding.left > mediaPadding.right
                ? mediaPadding.left
                : mediaPadding.right)
            .clamp(0.0, 48.0);
    final compactWideRailInsetBonus = (compactWideSystemInset * 0.3).clamp(
      0.0,
      12.0,
    );
    final sideRailWidth = useCompactWideLandscape
        ? ((((safeHorizontalWidth / 18) * 1.2) + compactWideRailInsetBonus) *
                  1.3)
              .clamp(57.2, 75.4)
        : useTabletRailStyle
        ? _kTouchRailWidth
        : (isPhoneFormFactor
              ? (screenWidth * 0.22).clamp(188.0, 236.0)
              : desktopSidebarWidth);
    // Touch layouts have no sidebar sub-links: Library shows its own TabBar.
    final showLibrarySubNavigation =
        useDesktopShell &&
        screenWidth >= kAdaptiveExpandedWidth &&
        !isPhoneFormFactor;
    final allowScrollableRail = !isPhoneFormFactor && !useCompactWideLandscape;
    // Only touch layouts (phone, bottom-nav tablet, touch rail) take a dock
    // style and a progress variant; every other strip stays the docked bar
    // with its Edge Line.
    final touchDock = !useDesktopShell && !useCompactWideLandscape;
    // A tablet or rail card is taller, wider-margined and shows skip and Queue.
    final wideDock = touchDock && (useRailNavigation || !isPhoneFormFactor);
    // The phone bottom-nav shell takes a Nav Bar Style; the bottom-nav tablet
    // keeps its own bar (null), and rails, strips and desktop have none.
    final navStyle =
        isPhoneFormFactor &&
            !useDesktopShell &&
            !useRailNavigation &&
            !useSideStripNav
        ? NavBarStyle.fromKey(
            ref.watch(
              appSettingsProvider.select(
                (s) => s.asData?.value.navBarStyle ?? 'floating',
              ),
            ),
          )
        : null;
    final phoneNavBar = navStyle != null;
    final dockStyle = touchDock
        ? MiniDockStyle.fromKey(
            ref.watch(
              appSettingsProvider.select(
                (s) =>
                    s.asData?.value.miniPlayerStyleFor(
                      phoneNavBar: phoneNavBar,
                    ) ??
                    'floating',
              ),
            ),
          )
        : MiniDockStyle.docked;
    // Settings, Search and the Downloads manager draw one card with the mini
    // player under their bottom field (S-M1, DL1); the shell then makes its
    // own card transparent. Only the compact phone layout draws it (wider
    // pages have no card); Search then always, Settings and Downloads only in
    // portrait, so the rest keep the shell's opaque card (UX-29).
    final routePath = GoRouter.of(context).state.uri.path;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final oneDockRoute =
        touchDock &&
        !wideDock &&
        adaptiveContext.adaptiveLayoutClass ==
            AdaptiveLayoutClass.phoneCompact &&
        (routePath == AppRoutes.search ||
            (portrait &&
                (routePath == AppRoutes.settings ||
                    routePath == AppRoutes.downloadsManage)));
    final mergedDock = showPlayer && oneDockRoute;
    // Floating nav + Floating mini player on a phone: one object, the
    // player row over the nav row (#1325). The same gate as the Player
    // Separation setting, so the two never disagree. It wins over the one-dock
    // pages above: they keep their own field card, without the player, above
    // the object, so the object never splits when a tab opens Search.
    final mergedObject =
        navStyle != null &&
        showsPlayerSeparationRow(
          context,
          navBarStyle: navStyle.name,
          miniPlayerStyle: dockStyle.name,
        );
    final pageCardWithPlayer = mergedDock && !mergedObject;
    // Nav Bar Labels (both styles): Icon Only drops the label row (Floating
    // 52 dp alone, 48 dp as the merged nav row; Docked 48 dp).
    final navLabels = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.floatingNavLabels ?? 'labels',
      ),
    );
    final navIconsOnly = navLabels == 'icons';
    // Every phone bar style: the Floating bar leaves the page showing behind
    // the buttons, and the Docked bar (which paints over the band while shown)
    // slides away with Hide on Scroll.
    final threeButtonBand = navStyle != null
        ? threeButtonBandHeight(
            platform: Theme.of(context).platform,
            viewPaddingBottom: mediaViewPadding.bottom,
          )
        : 0.0;
    final mergedNavRow = mergedObject
        ? navBarGeometry(
            NavBarStyle.floating,
            iconsOnly: navIconsOnly,
            merged: true,
          ).barHeight
        : 0.0;
    // What the merged object draws inside itself, on the page and on the
    // player sheet as it closes into it.
    final playerSeparation = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.playerSeparation ?? 'none',
      ),
    );
    // Hide on Scroll rides the phone bar only, and never with a screen reader.
    final hideOnScroll = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.navHideOnScroll ?? false,
      ),
    );
    // The merged layout holds even with nothing playing: the object's surface
    // then draws the nav-only capsule, so the player row can arrive into it.
    // Only the arrival host drives it, and it is unmounted in the desktop and
    // rail layouts: there the shell keeps it in step, so a rotation back finds
    // no stale row.
    if (!_dockPresenceSeeded || useDesktopShell || useRailNavigation) {
      _dockPresenceSeeded = true;
      _dockPresence.value = showPlayer ? 1 : 0;
    }
    _hideNavOnScroll =
        navStyle != null &&
        hideOnScroll &&
        !MediaQuery.accessibleNavigationOf(context);
    // Whatever turns Hide on Scroll off (the setting, TalkBack, a layout
    // without the phone bar) must not leave the bar hidden. Never drive the
    // controller from build itself.
    if (!_hideNavOnScroll && _navHide.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_hideNavOnScroll) _setNavHidden(false);
      });
    }
    ref.listen<bool>(playerSheetExpandedProvider, (previous, expanded) {
      if (expanded) _setNavHidden(false);
    });
    final dockProgress = touchDock
        ? MiniProgressStyle.fromKey(
            ref.watch(
              appSettingsProvider.select(
                (s) => s.asData?.value.miniPlayerProgress ?? 'ring',
              ),
            ),
          )
        : MiniProgressStyle.edgeLine;
    // A floating card clears the system gesture area where no navigation bar
    // sits under it (the side strip); bottom tabs carry that area themselves.
    final dockFloor = useSideStripNav
        ? math.max<double>(
            0,
            math.max<double>(
                  MediaQuery.systemGestureInsetsOf(context).bottom,
                  defaultTargetPlatform == TargetPlatform.android ? 24 : 0,
                ) -
                // viewPadding, not padding: the keyboard zeroes padding.bottom
                // and the slot must not grow when it opens.
                mediaViewPadding.bottom,
          )
        : 0.0;
    final dockGeometry = miniDockGeometry(
      dockStyle,
      gestureFloor: dockFloor,
      paneWidth: wideDock ? screenWidth : null,
      merged: mergedObject,
    );
    // A floating card sits over the page: the page runs under it and reads the
    // slot as its bottom padding. The Docked strip keeps a section of its own.
    // The merged object keeps its slot and veil while the player row leaves.
    final dockedPhone = dockStyle.isDocked && navStyle != null;
    final scrollUnder =
        touchDock &&
        (!dockStyle.isDocked || dockedPhone) &&
        (showPlayer || (mergedObject && _dockPresence.value > 0));
    // The styled phone page runs behind the bar too (the capsule's side and
    // bottom gaps and a hidden bar must not show a blank band), so the bar is
    // part of the page's bottom padding instead of space beside the page.
    final underNav = navStyle != null;
    final dockCardRadius = miniDockCardRadius(
      ref.watch(miniPlayerArtShapeProvider),
      dockGeometry.coverExtent,
    );
    // The rail's mini player: the same strip for the Docked bar and the card.
    final railFadeDuration = MotionPolicy.of(context).reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);
    Widget railFade(Widget child) => AnimatedOpacity(
      key: const ValueKey<String>('railBottomMiniPlayerFade'),
      duration: railFadeDuration,
      opacity: isExpanded ? 0 : 1,
      child: IgnorePointer(
        ignoring: isExpanded,
        child: ExcludeFocus(
          excluding: isExpanded,
          child: ExcludeSemantics(excluding: isExpanded, child: child),
        ),
      ),
    );
    Widget railStrip({
      required bool flatten,
      required bool skip,
      required bool verticalExpand,
    }) => _MiniPlayerStrip(
      playback: playback,
      flattenWideStyle: flatten,
      wide: wideDock,
      showSkipButtons: skip,
      enableVerticalExpandGesture: verticalExpand,
      songTitle: songTitle,
      songArtist: songArtistText,
      coverArtId: coverArtId,
      coverArtUrl: coverArtUrl,
      isExternalSource: isExternalSource,
      isRadio: playback.isRadioMode,
      radioArtUrl: playback.radioStation?.nowPlayingArtUrl,
      dockStyle: dockStyle,
      progressStyle: dockProgress,
      onTap: () {
        NavService.dismissKeyboard(context);
        ref.read(playerOverlayStackProvider.notifier).expand();
      },
    );
    // The compact wide strip also grows by the real bottom inset (a home
    // indicator, a Duo status strip) so its content stays above it.
    final compactMiniPlayerBottomInset = useCompactWideLandscape
        ? mediaViewPadding.bottom
        : 0.0;
    // compactWideLandscape only resolves for landscape viewports whose shortest
    // side is under 600 dp (landscape phones and short car displays), so the
    // strip uses the normal phone bar height plus the inset above (#758).
    final compactBottomMiniPlayerHeight = useCompactWideLandscape
        ? kMiniPlayerHeight + compactMiniPlayerBottomInset
        : (screenHeight * 0.18).clamp(80.0, 140.0);
    if (!adaptiveInputPolicy.enableDesktopCommandShortcuts &&
        _showQuickSearchOverlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        AppLogger.debug(
          '[ACP_INPUT] quickSearch force-closed because desktop shortcuts disabled',
        );
        _closeQuickSearchOverlay();
      });
    }
    final background = ref.watch(nowPlayingBackgroundProvider);
    if (showPlayer &&
        background == NowPlayingBackground.artwork &&
        !NavisColorStyleData.of(context).flatNowPlaying) {
      final id = coverArtId?.trim() ?? '';
      final revision = currentSongAsync.asData?.value?.coverArtRevision ?? 0;
      final source = id.isNotEmpty
          ? ref
                .watch(
                  coverArtImageSourceProvider((
                    id,
                    kCoverArtStandardSize,
                    revision,
                  )),
                )
                .asData
                ?.value
          : (nowPlayingArtUrl?.trim().isNotEmpty ?? false)
          ? resolveNowPlayingImageProvider(
              ref: ref,
              artUrl: nowPlayingArtUrl,
              size: kCoverArtStandardSize,
            )
          : null;
      if (source != null) {
        final key = nowPlayingArtworkImageKey(
          coverArtId: id,
          artUrl: nowPlayingArtUrl,
          revision: revision,
          source: source,
        );
        ref.watch(
          nowPlayingArtworkPrewarmProvider((
            key,
            source,
            id.isEmpty
                ? null
                : coverArtImageCacheKey(
                    id,
                    kCoverArtStandardSize,
                    revision: revision,
                  ),
          )),
        );
      }
    }
    final brightness = Theme.of(context).brightness;
    final nowPlayingVisualPrewarmKey = showPlayer
        ? nowPlayingVisualCacheKeyFor(
            brightness: brightness,
            coverArtId: coverArtId,
            artUrl: nowPlayingArtUrl,
          )
        : null;

    if (nowPlayingVisualPrewarmKey != _lastNowPlayingVisualPrewarmKey) {
      _lastNowPlayingVisualPrewarmKey = nowPlayingVisualPrewarmKey;
      if (nowPlayingVisualPrewarmKey != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          unawaited(
            prewarmNowPlayingVisuals(
              context: context,
              ref: ref,
              brightness: brightness,
              coverArtId: coverArtId,
              artUrl: nowPlayingArtUrl,
            ),
          );
        });
      }
    }

    if (showPlayer &&
        currentSongId != null &&
        currentSongId != _lastNowPlayingLyricsPrewarmSongId) {
      final lyricsSongId = currentSongId;
      _lastNowPlayingLyricsPrewarmSongId = lyricsSongId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        unawaited(() async {
          try {
            await ref.read(lyricsProvider(lyricsSongId).future);
          } on Object {
            // Best-effort preload: keep navigation smooth, ignore fetch errors.
          }
        }());
      });
    }

    if (useCompactWideLandscape && showQueueOverlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        _hideQueueImmediately();
      });
    }
    final railDestinations = <_ShellDestination>[
      _ShellDestination(
        icon: Icons.home_outlined,
        selectedIcon: Icons.home_rounded,
        label: l10n.navHome,
      ),
      _ShellDestination(
        icon: Icons.library_music_outlined,
        selectedIcon: Icons.library_music_rounded,
        label: l10n.navLibrary,
      ),
      _ShellDestination(
        icon: Icons.search,
        selectedIcon: Icons.search_rounded,
        label: l10n.navSearch,
      ),
      _ShellDestination(
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: l10n.navSettings,
      ),
    ];

    void onDestinationSelected(int index) {
      final overlay = ref.read(playerOverlayStackProvider.notifier);
      if (showQueueOverlay) {
        _hideQueueImmediately();
      }
      if (isExpanded) {
        overlay.collapse();
      }
      _navExpandRequestNotifier.value++;
      final branchIndex = visibleBranchIndices[index];
      if (branchIndex == ShellBranch.search.index &&
          branchIndex == navigationShell.currentIndex) {
        // Re-selecting Search focuses its field; arriving from another tab
        // shows the results without raising the keyboard.
        ref.read(searchFocusRequestProvider.notifier).increment();
      }
      if (branchIndex == ShellBranch.home.index &&
          branchIndex == navigationShell.currentIndex) {
        ref.read(homeScrollToTopRequestProvider.notifier).request();
      }
      if (branchIndex == ShellBranch.settings.index &&
          branchIndex == navigationShell.currentIndex) {
        ref.read(settingsScrollToTopRequestProvider.notifier).request();
      }
      if (branchIndex == ShellBranch.library.index &&
          branchIndex == navigationShell.currentIndex) {
        ref.read(libraryScrollToTopRequestProvider.notifier).request();
        // Re-selecting Library returns to the section it was showing rather
        // than the bare branch root.
        NavService.openLibrarySection(context, ref, selectedLibrarySection);
        return;
      }
      NavService.switchTab(
        context,
        ref,
        navigationShell,
        ShellBranch.fromIndex(branchIndex),
        initialLocation: branchIndex == navigationShell.currentIndex,
      );
    }

    void onLibrarySectionSelected(LibrarySection section) {
      final overlay = ref.read(playerOverlayStackProvider.notifier);
      if (showQueueOverlay) {
        _hideQueueImmediately();
      }
      if (isExpanded) {
        overlay.collapse();
      }
      final wasSameSection =
          navigationShell.currentIndex == ShellBranch.library.index &&
          selectedLibrarySection == section;
      NavService.openLibrarySection(context, ref, section);
      if (wasSameSection) {
        ref.read(libraryScrollToTopRequestProvider.notifier).request();
      }
    }

    void submitQuickSearch(
      String rawQuery, {
      SearchResultType? filter,
      required bool explicitFilter,
    }) {
      final query = rawQuery.trim();
      AppLogger.debug(
        '[ACP_INPUT] quickSearch submitted length=${query.length} '
        'filter=${filter?.name} explicitFilter=$explicitFilter',
      );
      // New shortcut searches start compact unless the overlay filter was
      // explicitly changed for this submit.
      if (!explicitFilter) {
        ref.read(searchFilterProvider.notifier).select(null);
      } else {
        ref.read(searchFilterProvider.notifier).select(filter);
      }
      if (query.isNotEmpty) {
        ref.read(searchQueryProvider.notifier).submit(query);
        unawaited(
          ref.read(navisDatabaseProvider).historyDao.saveSearchQuery(query),
        );
      }
      _closeQuickSearchOverlay(restoreFocus: false);
      onDestinationSelected(ShellBranch.search.index);
    }

    // S4: the Queue and Info buttons and Cmd+J. Same tab on screen closes the
    // panel, another tab switches to it. Docked (1200+) only the settings
    // change; below that, or when the style is Floating, the queue route
    // carries the overlay.
    Future<void> toggleSidePanel(String tab, {FocusNode? invoker}) async {
      if (!useDesktopShell) {
        if (showQueueOverlay) {
          _hideQueueWithAnimation();
        } else {
          _showQueueOverlay(queueOnly: false);
        }
        return;
      }
      final shown = shownSidePanelTab == tab;
      if (dockSidePanel) {
        // Read-modify-write in the DAO: a second click before the settings
        // stream re-emits still sees the first.
        await _writeSidePanel((dao) => dao.toggleDesktopSidePanel(tab));
        return;
      }
      if (shown) {
        _hideQueueWithAnimation();
        return;
      }
      // The tab lands first so the overlay never paints the stale one.
      if (sidePanelTab != tab) {
        await _writeSidePanel((dao) => dao.updateDesktopSidePanel(tab: tab));
      }
      if (!showQueueOverlay && mounted) {
        _showQueueOverlay(queueOnly: true, invokerFocusNode: invoker);
      }
    }

    Future<void> executeDesktopCommand(DesktopCommandAction action) async {
      final hasPlayback = ref.read(playerStateProvider).hasActivePlayback;
      final expanded = ref.read(playerSheetExpandedProvider);
      final queueVisible = ref.read(queueOverlayVisibleProvider);
      AppLogger.debug(
        '[ACP_INPUT] desktopCommand action=${action.name} quickSearch=$_showQuickSearchOverlay queue=$queueVisible expanded=$expanded hasPlayback=$hasPlayback',
      );
      // Mini Player shows no pages or shell panels, and a route above the
      // shell (root route, dialog or menu) covers them, so commands that would
      // change them are ignored rather than acting invisibly.
      if (_pageCommands.contains(action) &&
          ((desktopRuntime &&
                  ref.read(desktopWindowControllerProvider).isMiniPlayerMode) ||
              !(ModalRoute.of(context)?.isCurrent ?? true))) {
        return;
      }
      switch (action) {
        case DesktopCommandAction.focusSearch:
          // Unlike Go to Search, this also focuses the field. The request is
          // sent after the tab switch so a first visit's page sees it.
          onDestinationSelected(ShellBranch.search.index);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ref.read(searchFocusRequestProvider.notifier).increment();
            }
          });
          return;
        case DesktopCommandAction.openQuickSearch:
          // Settings has its own search: with its field on screen (the list
          // root, or the index beside an open page) the shortcut focuses it.
          // Now Playing, an open quick search and the queue overlay (the
          // docked panel leaves it visible) cover the field.
          if (!expanded &&
              !queueVisible &&
              !_showQuickSearchOverlay &&
              navigationShell.currentIndex == ShellBranch.settings.index &&
              (GoRouter.of(context).state.uri.path == AppRoutes.settings ||
                  settingsTwoPane(
                    desktopShell: adaptiveContext.useDesktopShell,
                    phoneFormFactor: adaptiveContext.isPhoneFormFactor,
                    windowWidth: MediaQuery.sizeOf(context).width,
                  ))) {
            ref.read(settingsSearchFocusRequestProvider.notifier).request();
            return;
          }
          _openQuickSearchOverlay();
          return;
        case DesktopCommandAction.toggleQueue:
          if (!hasPlayback) {
            return;
          }
          await toggleSidePanel('queue');
          return;
        case DesktopCommandAction.toggleNowPlaying:
          // A focused popup route (menu, dialog, sheet) closes itself on
          // Escape; popping here too would also leave the page beneath it.
          if (desktopFocusInPopupRoute()) {
            return;
          }
          // A modal above the stage, quick search or queue (settings sheet,
          // dialog) takes this Escape itself and closes alone; nothing
          // beneath it is dismissed.
          final modalOnTop = !(ModalRoute.of(context)?.isCurrent ?? true);
          if (modalOnTop &&
              (expanded ||
                  _showQuickSearchOverlay ||
                  ref.read(queueOverlayVisibleProvider))) {
            return;
          }
          // Escape: close the top-most surface without leaving the page.
          if (_dismissTopShellSurface()) {
            return;
          }
          if (expanded) {
            AppLogger.debug(
              '[ACP_INPUT] desktopCommand escape collapsed now-playing',
            );
            _closeDesktopStage();
            return;
          }
          // Dismiss any Navigator-pushed modal (dialog, bottom sheet, etc.)
          // before falling through to no-op.
          final rootNav = Navigator.maybeOf(context, rootNavigator: true);
          if (rootNav != null && rootNav.canPop()) {
            AppLogger.debug(
              '[ACP_INPUT] desktopCommand escape popped navigator modal',
            );
            // maybePop, so a route's PopScope (the EQ editor's discard prompt)
            // decides instead of being bypassed.
            unawaited(rootNav.maybePop());
          } else {
            AppLogger.debug(
              '[ACP_INPUT] desktopCommand escape no-op (nothing to dismiss)',
            );
          }
          return;
        case DesktopCommandAction.goHome:
          onDestinationSelected(ShellBranch.home.index);
          return;
        case DesktopCommandAction.goLibrary:
          // Cycling sections only makes sense on the Library root; from a
          // Library detail page, or another tab, the shortcut opens Library.
          final onLibraryRoot =
              navigationShell.currentIndex == ShellBranch.library.index &&
              GoRouter.of(context).state.uri.path == AppRoutes.library;
          if (!onLibraryRoot) {
            onDestinationSelected(ShellBranch.library.index);
          } else {
            // Already on library — cycle to the next available section.
            final availableSections = visibleLibrarySections;
            if (availableSections.isEmpty) {
              return;
            }
            final currentIdx = availableSections.indexOf(
              selectedLibrarySection,
            );
            final nextIdx = (currentIdx + 1) % availableSections.length;
            onLibrarySectionSelected(availableSections[nextIdx]);
          }
          return;
        case DesktopCommandAction.goSearch:
          onDestinationSelected(ShellBranch.search.index);
          return;
        case DesktopCommandAction.goSettings:
          onDestinationSelected(ShellBranch.settings.index);
          return;
        case DesktopCommandAction.navigateBack:
          await NavService.navigateHistory(ref, forward: false);
          return;
        case DesktopCommandAction.navigateForward:
          await NavService.navigateHistory(ref, forward: true);
          return;
        case DesktopCommandAction.playPause:
          final handler = ref.read(audioHandlerProvider);
          if (handler == null) return;
          await desktopPlayPause(handler, ref.read(playerStateProvider));
          return;
        case DesktopCommandAction.nextTrack:
          final handler = ref.read(audioHandlerProvider);
          if (handler == null) return;
          await desktopNextTrack(handler, ref.read(playerStateProvider));
          return;
        case DesktopCommandAction.previousTrack:
          final handler = ref.read(audioHandlerProvider);
          if (handler == null) return;
          await desktopPreviousTrack(handler, ref.read(playerStateProvider));
          return;
        case DesktopCommandAction.refreshLibrary:
          unawaited(ref.read(librarySyncControllerProvider.notifier).syncNow());
          return;
        case DesktopCommandAction.forceRescanLibrary:
          // A full resync is heavy and one mistyped chord from Refresh, so it
          // asks first, with the Settings repair wording. A dialog already open
          // means it has asked.
          if (ModalRoute.of(context)?.isCurrent == false) return;
          final l10n = AppLocalizations.of(context)!;
          final confirmed = await showConfirmDialog(
            context,
            title: l10n.syncSettingsRepairLibraryMetadata,
            message: l10n.syncSettingsRepairLibraryMetadataDescription,
            confirmLabel: l10n.syncSettingsRepairLibraryMetadata,
          );
          if (!confirmed || !mounted || !context.mounted) return;
          // Without this consent a metered full resync is refused silently.
          final metered = ref.read(syncNetworkPolicyProvider).isMetered;
          if (metered) {
            final allowed = await showConfirmDialog(
              context,
              title: l10n.syncSettingsRepairMeteredConfirmTitle,
              message: l10n.syncSettingsRepairMeteredConfirmBody,
              confirmLabel: l10n.syncSettingsRepairMeteredConfirmAction,
            );
            if (!allowed || !mounted) return;
          }
          unawaited(
            ref
                .read(librarySyncControllerProvider.notifier)
                .forceFullSync(allowMeteredBroadOverride: metered),
          );
          return;
        case DesktopCommandAction.speedUp:
        case DesktopCommandAction.speedDown:
        case DesktopCommandAction.speedReset:
          // Radio always plays at 1x; the saved song speed stays untouched.
          if (ref.read(playerStateProvider).isRadioMode) return;
          final result = await nudgePlaybackSpeed(
            ref,
            hundredths: switch (action) {
              DesktopCommandAction.speedUp => 10,
              DesktopCommandAction.speedDown => -10,
              _ => null,
            },
          );
          if (result == null || !mounted || !context.mounted) return;
          final l10n = AppLocalizations.of(context)!;
          final speed =
              ref
                  .read(playbackAdjustmentsProvider)
                  .asData
                  ?.value
                  .values
                  .speed ??
              1;
          _appNoticeController.show(
            duration: const Duration(milliseconds: 1200),
            message: switch (result) {
              PlaybackSpeedNudgeResult.changed =>
                l10n.playbackSpeedChangedNotice(
                  l10n.playbackSpeedMultiplierValue(
                    formatAdjustmentNumber(speed, signed: false),
                  ),
                ),
              PlaybackSpeedNudgeResult.minimumReached =>
                l10n.playbackSpeedMinimumReached,
              PlaybackSpeedNudgeResult.maximumReached =>
                l10n.playbackSpeedMaximumReached,
            },
          );
          return;
      }
    }

    // Cache policy and executor so the global keyboard handler can read them
    // outside of build() (InheritedWidget lookups from a descendant scope are
    // not visible via this widget's own context).
    _cachedInputPolicy = adaptiveInputPolicy;
    _executeDesktopCommand = executeDesktopCommand;

    // The desktop Now Playing stage: the page area's Now Playing, built on the
    // rail host's pattern. The panel toggle goes through toggleSidePanel, so
    // the stage never takes the queue route's overlay-then-dock path.
    Widget? desktopStage;
    if (useDesktopShell &&
        showPlayer &&
        showDesktopStage &&
        !isMiniPlayerMode) {
      final stageL10n = AppLocalizations.of(context)!;
      final stageColors = Theme.of(context).colorScheme;
      desktopStage = NowPlayingScreen(
        key: const ValueKey<String>('desktopStage'),
        wideEmbeddedMode: true,
        desktopStage: true,
        initialShowLyrics: _desktopStageLyrics,
        upNextHidden: shownSidePanelTab == 'queue',
        artworkFailedKey: _nowPlayingArtworkFailedKey,
        onShowQueue: () => unawaited(toggleSidePanel('queue')),
        onCollapse: _closeDesktopStage,
        onBackInterceptorChanged: _setNowPlayingBackInterceptor,
        topBarTrailing: <Widget>[
          IconButton(
            key: const ValueKey<String>('desktopStageSidePanelButton'),
            tooltip: stageL10n.desktopSidePanelSectionLabel,
            icon: const Icon(Icons.view_sidebar_outlined),
            color: shownSidePanelTab != null ? stageColors.primary : null,
            onPressed: playback.isRadioMode
                ? null
                : () => unawaited(
                    toggleSidePanel(shownSidePanelTab ?? sidePanelTab),
                  ),
          ),
          IconButton(
            key: const ValueKey<String>('desktopStageMiniPlayerButton'),
            tooltip: stageL10n.desktopMiniPlayerOpen,
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
            onPressed: () => unawaited(
              ref.read(desktopWindowControllerProvider).setMiniPlayerMode(true),
            ),
          ),
        ],
      );
    }

    // The sidebar shows Library sections only in these layouts; auto-hide
    // counts as hidden so the Library page does not reflow on hover.
    final sidebarAllowsLibrarySections =
        showLibrarySubNavigation && navbarStyle != 'icons' && !navbarAutohide;
    final hasBottomNav = !useDesktopShell && !useRailNavigation;
    final shell = LibrarySectionNavigationScope(
      sidebarAllowsSections: sidebarAllowsLibrarySections,
      sectionsFit: _librarySectionsFitSidebar,
      child: AdaptiveContextScope(
        adaptiveContext: adaptiveContext,
        child: AdaptiveInputPolicyScope(
          policy: adaptiveInputPolicy,
          child: BackButtonListener(
            onBackButtonPressed: () async {
              // Let modal routes above the shell (dialogs, sheets) handle back
              // themselves — only intercept when the shell route is topmost.
              if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
                return false;
              }
              _handleShellBack();
              return true;
            },
            child: PopScope(
              // canPop: false means the shell route itself cannot be popped by the
              // Navigator. Shell-managed player overlays are dismissed explicitly in
              // NavService.handleSystemBack, and Navigator-owned modal routes above
              // this shell are ignored by the route-current guard below.
              canPop: false,
              onPopInvokedWithResult: (didPop, _) {
                // route. Navigator-owned modals above the shell should consume back
                // without also mutating the shell state underneath.
                if (didPop || !(ModalRoute.of(context)?.isCurrent ?? true)) {
                  return;
                }
                _handleShellBack();
              },
              child: AppNoticeScope(
                notifier: _appNoticeController,
                child: Scaffold(
                  key: const ValueKey<String>('appShellScaffold'),
                  // The bottom navigation bar keeps its size and the body runs
                  // behind it, so the player sheet can cover the bar without
                  // resizing the page on every animation frame.
                  extendBody: hasBottomNav,
                  // Keep the expanded player at full height even if a hidden text field
                  // elsewhere (e.g. Search) still has keyboard insets in flight.
                  resizeToAvoidBottomInset:
                      !useCompactWideLandscape && !(showPlayer && isExpanded),
                  body: _BottomNavInsetScope(
                    enabled: hasBottomNav,
                    child: Stack(
                      children: <Widget>[
                        if (useDesktopShell &&
                            (!isMiniPlayerMode || _lastDesktopViewSize != null))
                          // Kept mounted, hidden, in Mini Player once Desktop
                          // View has been shown, so every tab keeps its pages;
                          // it must stay the first child.
                          _HiddenWorkspaceLayer(
                            key: const ValueKey<String>(
                              'desktopWorkspaceLayer',
                            ),
                            hidden: desktopRuntime && isMiniPlayerMode,
                            desktopViewSize: _lastDesktopViewSize ?? mediaSize,
                            child: _DesktopWorkspace(
                              sidebarWidth: desktopSidebarWidth,
                              navbarStyle: navbarStyle,
                              navbarAutohide: navbarAutohide,
                              expandRequestNotifier: _navExpandRequestNotifier,
                              selectedIndex: selectedIndex,
                              destinations: railDestinations,
                              showPlayer: showPlayer,
                              showQueueOverlay:
                                  showQueueOverlay && !dockSidePanel,
                              hasPlayerOverlay: hasPlayerOverlay,
                              navigationShell: navigationShell,
                              playback: playback,
                              songTitle: songTitle,
                              songArtist: songArtist,
                              songArtists: songArtists,
                              artistId: artistId,
                              albumId: albumId,
                              coverArtId: coverArtId,
                              coverArtUrl: coverArtUrl,
                              isExternalSource: isExternalSource,
                              onDestinationSelected: onDestinationSelected,
                              showLibrarySubNavigation:
                                  showLibrarySubNavigation,
                              librarySectionsFit: _librarySectionsFitSidebar,
                              selectedLibrarySection: highlightedLibrarySection,
                              visibleLibrarySections: visibleLibrarySections,
                              onLibrarySectionSelected:
                                  onLibrarySectionSelected,
                              allowScrollableRail: allowScrollableRail,
                              onToggleQueue: () => unawaited(
                                toggleSidePanel(
                                  'queue',
                                  // Return focus to the toggle only when
                                  // the keyboard opened the queue (#474):
                                  // a focused toggle would take Space.
                                  invoker:
                                      _desktopQueueToggleFocusNode
                                          .hasPrimaryFocus
                                      ? _desktopQueueToggleFocusNode
                                      : null,
                                ),
                              ),
                              onToggleInfo: () =>
                                  unawaited(toggleSidePanel('info')),
                              onDismissQueue: _hideQueueWithAnimation,
                              onCloseDockedSidePanel: () => unawaited(
                                _writeSidePanel(
                                  (dao) =>
                                      dao.updateDesktopSidePanel(open: false),
                                ),
                              ),
                              sidePanelTab: sidePanelTab,
                              dockedSidePanelTab: dockedSidePanelTab,
                              shownSidePanelTab: shownSidePanelTab,
                              onSidePanelTab: (tab) => unawaited(
                                _writeSidePanel(
                                  (dao) => dao.updateDesktopSidePanel(tab: tab),
                                ),
                              ),
                              queueToggleFocusNode:
                                  _desktopQueueToggleFocusNode,
                              stage: desktopStage,
                              onOpenStage: _openDesktopStage,
                              onOpenStageOnLyrics: () =>
                                  _openDesktopStage(lyrics: true),
                              onSystemBack: _handleShellBack,
                              onToggleAutohide: () async {
                                final db = ref.read(navisDatabaseProvider);
                                await db.appSettingsDao
                                    .updateDesktopNavbarAutohide(
                                      !navbarAutohide,
                                    );
                              },
                            ),
                          ),
                        if (useCompactWideLandscape && showPlayer)
                          // The Now Playing backdrop runs to every edge
                          // behind the rail and the inset strips while the
                          // player opens; the rail's own colour fades out.
                          Positioned.fill(
                            child: ValueListenableBuilder<double>(
                              valueListenable: _playerSheetProgress,
                              builder: (context, progress, _) => progress == 0
                                  ? const SizedBox.shrink()
                                  : Opacity(
                                      opacity: progress,
                                      child: NowPlayingBackdrop(
                                        key: const ValueKey<String>(
                                          'compactWideNowPlayingBackdrop',
                                        ),
                                        artworkFailedKey:
                                            _nowPlayingArtworkFailedKey,
                                        hasActivePlayback: showPlayer,
                                        coverArtId: coverArtId,
                                        coverArtRevision:
                                            currentSongAsync
                                                .asData
                                                ?.value
                                                ?.coverArtRevision ??
                                            0,
                                        artUrl: nowPlayingArtUrl,
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                            ),
                          ),
                        if (desktopRuntime && isMiniPlayerMode)
                          if (miniPlayerBelowMinimum)
                            const _DesktopMiniPlayerUndersizedSurface()
                          else
                            _DesktopMiniPlayerSurface(
                              playback: playback,
                              songTitle: songTitle,
                              songArtist: songArtistText,
                              coverArtId: coverArtId,
                              coverArtUrl: nowPlayingArtUrl,
                              isExternalSource: isExternalSource,
                              onBackInterceptorChanged:
                                  _setNowPlayingBackInterceptor,
                              onCompactWideOverlayActiveChanged:
                                  _handleCompactWideOverlayActiveChanged,
                              onCompactWideQueueRequestChanged:
                                  _handleCompactWideQueueRequestChanged,
                            )
                        else if (useDesktopShell)
                          const SizedBox.shrink()
                        else if (useRailNavigation)
                          Padding(
                            padding: useCompactWideLandscape
                                // The rail side's inset lives inside
                                // _RailSurface so its colour reaches the
                                // screen edge; only the page side pads here.
                                ? EdgeInsets.only(
                                    left: ltr ? 0 : mediaPadding.left,
                                    right: ltr ? mediaPadding.right : 0,
                                  )
                                : EdgeInsets.zero,
                            // Each side of the Row takes its own system inset
                            // (a notch, a status strip) so a page never sits
                            // under one and the rail's background still runs
                            // to the screen edge. Compact wide pads it here.
                            child: IgnorePointer(
                              ignoring: railCovered,
                              child: ExcludeFocus(
                                excluding: railCovered,
                                child: ExcludeSemantics(
                                  excluding: railCovered,
                                  child: ConsumedRightInset(
                                    inset: useCompactWideLandscape || !ltr
                                        ? 0
                                        : mediaPadding.right,
                                    leftInset: useCompactWideLandscape || ltr
                                        ? 0
                                        : mediaPadding.left,
                                    child: Row(
                                      children: <Widget>[
                                        _RailSurface(
                                          progress: useCompactWideLandscape
                                              ? _playerSheetProgress
                                              : null,
                                          child: SafeArea(
                                            left: ltr,
                                            right: !ltr,
                                            minimum: EdgeInsets.only(
                                              bottom: mediaViewPadding.bottom,
                                            ),
                                            child: SideInsetsConsumed(
                                              child: SizedBox(
                                                key: const ValueKey<String>(
                                                  'touchRailRegion',
                                                ),
                                                width: sideRailWidth,
                                                child: Padding(
                                                  padding:
                                                      useCompactWideLandscape
                                                      ? const EdgeInsets.fromLTRB(
                                                          0,
                                                          8,
                                                          0,
                                                          8,
                                                        )
                                                      : useTabletRailStyle
                                                      ? EdgeInsets.zero
                                                      : const EdgeInsets.fromLTRB(
                                                          18,
                                                          14,
                                                          18,
                                                          14,
                                                        ),
                                                  child: useCompactWideLandscape
                                                      ? _CompactIconRail(
                                                          destinations:
                                                              railDestinations,
                                                          selectedIndex:
                                                              selectedIndex,
                                                          onDestinationSelected:
                                                              onDestinationSelected,
                                                        )
                                                      : useTabletRailStyle
                                                      ? _TouchRail(
                                                          destinations:
                                                              railDestinations,
                                                          selectedIndex:
                                                              selectedIndex,
                                                          onDestinationSelected:
                                                              onDestinationSelected,
                                                        )
                                                      : _RailSidebar(
                                                          navbarStyle:
                                                              navbarStyle,
                                                          selectedIndex:
                                                              selectedIndex,
                                                          onDestinationSelected:
                                                              onDestinationSelected,
                                                          destinations:
                                                              railDestinations,
                                                          showLibrarySubNavigation:
                                                              showLibrarySubNavigation,
                                                          librarySectionsFit:
                                                              _librarySectionsFitSidebar,
                                                          selectedLibrarySection:
                                                              highlightedLibrarySection,
                                                          visibleLibrarySections:
                                                              visibleLibrarySections,
                                                          onLibrarySectionSelected:
                                                              onLibrarySectionSelected,
                                                          allowScrollableRail:
                                                              allowScrollableRail,
                                                        ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: SafeArea(
                                            left:
                                                !useCompactWideLandscape &&
                                                !ltr,
                                            top: false,
                                            right:
                                                !useCompactWideLandscape && ltr,
                                            bottom:
                                                !(useCompactWideLandscape &&
                                                    showPlayer),
                                            // viewPadding (not padding) covers car
                                            // bars that report as gesture-nav insets
                                            // (padding.bottom = 0). A phone with no
                                            // bottom inset gets no stand-in band: the
                                            // old status-bar-height proxy is gone.
                                            // In compact-wide playback, the mini
                                            // player itself owns the bottom edge, so
                                            // do not reserve a second gap below it.
                                            minimum: EdgeInsets.only(
                                              bottom:
                                                  useCompactWideLandscape &&
                                                      showPlayer
                                                  ? 0
                                                  : mediaViewPadding.bottom,
                                            ),
                                            child: SideInsetsConsumed(
                                              child: NotificationListener<NavigationNotification>(
                                                // Absorb branch-level NavigationNotification so
                                                // canHandlePop:false from the branch navigator
                                                // never reaches the Router and sets
                                                // setFrameworkHandlesBack(false) on Android 14+.
                                                onNotification: (_) => true,
                                                child: NavigatorPopHandler<Object?>(
                                                  enabled: true,
                                                  onPopWithResult: (result) {
                                                    _handleShellBack();
                                                  },
                                                  child:
                                                      useCompactWideLandscape &&
                                                          showPlayer
                                                      ? Stack(
                                                          children: <Widget>[
                                                            // Inset the content area from the
                                                            // bottom so the mini player strip
                                                            // never covers page content.
                                                            AnimatedPositioned(
                                                              key:
                                                                  const ValueKey<
                                                                    String
                                                                  >(
                                                                    'compactWideContentInset',
                                                                  ),
                                                              duration:
                                                                  MotionPolicy.of(
                                                                    context,
                                                                  ).reduceMotion
                                                                  ? Duration
                                                                        .zero
                                                                  : const Duration(
                                                                      milliseconds:
                                                                          280,
                                                                    ),
                                                              curve: Curves
                                                                  .easeOut,
                                                              top: 0,
                                                              left: 0,
                                                              right: 0,
                                                              bottom: isExpanded
                                                                  ? 0
                                                                  : compactBottomMiniPlayerHeight,
                                                              child: _ConsumedBottomInset(
                                                                reserve:
                                                                    isExpanded
                                                                    ? 0
                                                                    : compactBottomMiniPlayerHeight,
                                                                // Fully open, the
                                                                // pane shows the
                                                                // shell backdrop;
                                                                // hide the opaque
                                                                // page (and its
                                                                // focus) but keep
                                                                // its state alive.
                                                                child: ValueListenableBuilder<double>(
                                                                  valueListenable:
                                                                      _playerSheetProgress,
                                                                  builder: (context, progress, child) => Opacity(
                                                                    key:
                                                                        const ValueKey<
                                                                          String
                                                                        >(
                                                                          'compactWidePageOpacity',
                                                                        ),
                                                                    opacity:
                                                                        progress >=
                                                                            1
                                                                        ? 0
                                                                        : 1,
                                                                    child: ExcludeFocus(
                                                                      excluding:
                                                                          progress >=
                                                                          1,
                                                                      child:
                                                                          child!,
                                                                    ),
                                                                  ),
                                                                  child:
                                                                      navigationShell,
                                                                ),
                                                              ),
                                                            ),
                                                            Positioned.fill(
                                                              child: ExpandablePlayerSheet(
                                                                isExpanded:
                                                                    isExpanded,
                                                                onExpand: () {
                                                                  NavService.dismissKeyboard(
                                                                    context,
                                                                  );
                                                                  ref
                                                                      .read(
                                                                        playerOverlayStackProvider
                                                                            .notifier,
                                                                      )
                                                                      .expand();
                                                                },
                                                                onCollapse: () => ref
                                                                    .read(
                                                                      playerOverlayStackProvider
                                                                          .notifier,
                                                                    )
                                                                    .collapse(),
                                                                onProgressChanged:
                                                                    _handleSheetProgress,
                                                                dragEnabled:
                                                                    !_compactWideInternalOverlayActive,
                                                                onSwipeUp: () =>
                                                                    _compactWideQueueRequestHandler
                                                                        ?.call(),
                                                                miniPlayer: SizedBox(
                                                                  key:
                                                                      const ValueKey<
                                                                        String
                                                                      >(
                                                                        'compactWideMiniPlayer',
                                                                      ),
                                                                  height:
                                                                      compactBottomMiniPlayerHeight,
                                                                  child: _MiniPlayerStrip(
                                                                    playback:
                                                                        playback,
                                                                    flattenWideStyle:
                                                                        true,
                                                                    compactWideLandscapeMode:
                                                                        true,
                                                                    showSkipButtons:
                                                                        true,
                                                                    bottomInset:
                                                                        compactMiniPlayerBottomInset,
                                                                    shortHeight:
                                                                        useCompactWideLandscape,
                                                                    enableVerticalExpandGesture:
                                                                        false,
                                                                    songTitle:
                                                                        songTitle,
                                                                    songArtist:
                                                                        songArtistText,
                                                                    coverArtId:
                                                                        coverArtId,
                                                                    coverArtUrl:
                                                                        coverArtUrl,
                                                                    isExternalSource:
                                                                        isExternalSource,
                                                                    isRadio:
                                                                        playback
                                                                            .isRadioMode,
                                                                    radioArtUrl:
                                                                        playback
                                                                            .radioStation
                                                                            ?.nowPlayingArtUrl,
                                                                    onTap: () {
                                                                      NavService.dismissKeyboard(
                                                                        context,
                                                                      );
                                                                      ref
                                                                          .read(
                                                                            playerOverlayStackProvider.notifier,
                                                                          )
                                                                          .expand();
                                                                    },
                                                                  ),
                                                                ),
                                                                fullPlayer: NowPlayingScreen(
                                                                  wideEmbeddedMode:
                                                                      true,
                                                                  compactWideLandscapeMode:
                                                                      useCompactWideLandscape,
                                                                  sheetProgress:
                                                                      _playerSheetProgress,
                                                                  artworkFailedKey:
                                                                      _nowPlayingArtworkFailedKey,
                                                                  onShowQueue: () =>
                                                                      _compactWideQueueRequestHandler
                                                                          ?.call(),
                                                                  onCollapse: () => ref
                                                                      .read(
                                                                        playerOverlayStackProvider
                                                                            .notifier,
                                                                      )
                                                                      .collapse(),
                                                                  onBackInterceptorChanged:
                                                                      _setNowPlayingBackInterceptor,
                                                                  onCompactWideOverlayActiveChanged:
                                                                      _handleCompactWideOverlayActiveChanged,
                                                                  onCompactWideQueueRequestChanged:
                                                                      _handleCompactWideQueueRequestChanged,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        )
                                                      : showPlayer
                                                      ? Stack(
                                                          children: <Widget>[
                                                            Positioned.fill(
                                                              // The player lives under the page, not in the rail.
                                                              // Now Playing slides over both. Floating and Compact
                                                              // cards float over the page (it scrolls under them);
                                                              // Docked keeps its strip in a Column of its own.
                                                              child: Column(
                                                                children: <Widget>[
                                                                  Expanded(
                                                                    child:
                                                                        scrollUnder
                                                                        ? Stack(
                                                                            fit:
                                                                                StackFit.expand,
                                                                            children: <Widget>[
                                                                              _ScrollUnderInset(
                                                                                slot: dockGeometry.slotHeight,
                                                                                child: navigationShell,
                                                                              ),
                                                                              // Same fade as the card, so the
                                                                              // veil is gone under Now Playing.
                                                                              Positioned.fill(
                                                                                child: AnimatedOpacity(
                                                                                  duration: railFadeDuration,
                                                                                  opacity: isExpanded ? 0 : 1,
                                                                                  child: Stack(
                                                                                    children: <Widget>[
                                                                                      _DockVeil(
                                                                                        key: const ValueKey<String>(
                                                                                          'dockScrollUnderVeil',
                                                                                        ),
                                                                                        height: dockGeometry.slotHeight,
                                                                                        style: dockStyle,
                                                                                        gestureFloor: dockFloor,
                                                                                        wide: wideDock,
                                                                                        radius: dockCardRadius,
                                                                                      ),
                                                                                    ],
                                                                                  ),
                                                                                ),
                                                                              ),
                                                                              Positioned(
                                                                                left: 0,
                                                                                right: 0,
                                                                                bottom: 0,
                                                                                child: railFade(
                                                                                  SizedBox(
                                                                                    key: const ValueKey<String>(
                                                                                      'railBottomMiniPlayer',
                                                                                    ),
                                                                                    height: dockGeometry.slotHeight,
                                                                                    child: railStrip(flatten: false, skip: dockStyle == MiniDockStyle.floating, verticalExpand: true),
                                                                                  ),
                                                                                ),
                                                                              ),
                                                                            ],
                                                                          )
                                                                        : navigationShell,
                                                                  ),
                                                                  if (!scrollUnder)
                                                                    railFade(
                                                                      // Grows past 64 px at large text scale (the page above is
                                                                      // Expanded, so it shrinks).
                                                                      ConstrainedBox(
                                                                        key:
                                                                            const ValueKey<
                                                                              String
                                                                            >(
                                                                              'railBottomMiniPlayer',
                                                                            ),
                                                                        constraints: const BoxConstraints(
                                                                          minHeight:
                                                                              kMiniPlayerHeight,
                                                                        ),
                                                                        child: railStrip(
                                                                          flatten:
                                                                              true,
                                                                          skip:
                                                                              true,
                                                                          verticalExpand:
                                                                              true,
                                                                        ),
                                                                      ),
                                                                    ),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                        )
                                                      : navigationShell,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          ConsumedRightInset(
                            inset: mediaPadding.right,
                            leftInset: mediaPadding.left,
                            child: _BottomNavInsetPadding(
                              enabled: !underNav,
                              child: Column(
                                children: <Widget>[
                                  Expanded(
                                    child: Builder(
                                      builder: (context) {
                                        final navInset = underNav
                                            ? _BottomNavInset.of(context)
                                            : 0.0;
                                        return Stack(
                                          fit: StackFit.expand,
                                          children: <Widget>[
                                            NotificationListener<
                                              UserScrollNotification
                                            >(
                                              onNotification: _onUserScroll,
                                              child: _ScrollUnderInset(
                                                slot: underNav
                                                    ? navInset +
                                                          (scrollUnder &&
                                                                  !mergedObject
                                                              ? dockGeometry
                                                                    .slotHeight
                                                              : 0)
                                                    : scrollUnder
                                                    ? dockGeometry.slotHeight
                                                    : null,
                                                navInset: navInset,
                                                // The merged object's player row
                                                // grows into the slot as it arrives.
                                                presence: mergedObject
                                                    ? _dockPresence
                                                    : null,
                                                presenceRow:
                                                    dockGeometry.slotHeight,
                                                frame: dockGeometry,
                                                radius: dockCardRadius,
                                                merged: pageCardWithPlayer,
                                                // One-dock pages clear the whole
                                                // merged object plus the usual gap.
                                                // It follows the object's arrival
                                                // and tuck, so it holds on these
                                                // pages while the row leaves.
                                                lift:
                                                    oneDockRoute && mergedObject
                                                    ? dockGeometry.slotHeight +
                                                          8
                                                    : 0,
                                                tuck: _navHide,
                                                tuckRow: mergedNavRow,
                                                tuckFloor:
                                                    mediaViewPadding.bottom,
                                                docked: dockStyle.isDocked,
                                                // Pages clear a right system strip
                                                // or a notch here, once; the player
                                                // sheet below keeps the real
                                                // padding and runs edge to edge.
                                                child: SafeArea(
                                                  top: false,
                                                  bottom: false,
                                                  child:
                                                      NotificationListener<
                                                        NavigationNotification
                                                      >(
                                                        // Absorb branch-level NavigationNotification so
                                                        // canHandlePop:false from the branch navigator
                                                        // never reaches the Router and sets
                                                        // setFrameworkHandlesBack(false) on Android 14+.
                                                        onNotification: (_) =>
                                                            true,
                                                        child:
                                                            NavigatorPopHandler<
                                                              Object?
                                                            >(
                                                              enabled: true,
                                                              onPopWithResult:
                                                                  (result) {
                                                                    _handleShellBack();
                                                                  },
                                                              child:
                                                                  navigationShell,
                                                            ),
                                                      ),
                                                ),
                                              ),
                                            ),
                                            if (scrollUnder && !dockedPhone)
                                              _DockVeil(
                                                key: const ValueKey<String>(
                                                  'dockScrollUnderVeil',
                                                ),
                                                height: dockGeometry.slotHeight,
                                                navRow: mergedNavRow,
                                                pageUnderBar: underNav,
                                                bottomOffset: navInset,
                                                tuckFloor:
                                                    mediaViewPadding.bottom,
                                                presence: mergedObject
                                                    ? _dockPresence
                                                    : null,
                                                tuck: navStyle == null
                                                    ? null
                                                    : _navHide,
                                                style: dockStyle,
                                                gestureFloor: dockFloor,
                                                wide: wideDock,
                                                radius: dockCardRadius,
                                                progress: _playerSheetProgress,
                                                merged: pageCardWithPlayer,
                                              ),
                                            if (mergedObject)
                                              _MergedDockSurface(
                                                key: const ValueKey<String>(
                                                  'mergedDockSurface',
                                                ),
                                                playerRow:
                                                    dockGeometry.slotHeight,
                                                navRow: mergedNavRow,
                                                bottom: navInset - mergedNavRow,
                                                presence: _dockPresence,
                                                tuck: _navHide,
                                                side: dockGeometry.side,
                                                radius: dockCardRadius,
                                                separation: playerSeparation,
                                              ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                  // The docked strip folds with the keyboard.
                                  Builder(
                                    builder: (context) => AnimatedContainer(
                                      key: const ValueKey<String>(
                                        'bottomNavPlayerReserve',
                                      ),
                                      duration:
                                          MotionPolicy.of(context).reduceMotion
                                          ? Duration.zero
                                          : const Duration(milliseconds: 260),
                                      curve: Curves.easeOutCubic,
                                      height:
                                          showPlayer &&
                                              !scrollUnder &&
                                              !_KeyboardUp.of(context)
                                          ? dockGeometry.slotHeight
                                          : 0.0,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (threeButtonBand > 0)
                          _ThreeButtonBand(
                            key: const ValueKey<String>('threeButtonBand'),
                            height: threeButtonBand,
                          ),
                        if (!useDesktopShell && !useRailNavigation)
                          _SlideUpPlayerTransition(
                            showPlayer: showPlayer,
                            presence: _dockPresence,
                            slide: !mergedObject,
                            child: FocusTraversalOrder(
                              order: const NumericFocusOrder(20),
                              child: Builder(
                                builder: (sheetContext) => ExpandablePlayerSheet(
                                  isExpanded: isExpanded,
                                  innerDrag: _playerInnerDrag,
                                  // A folded (invisible) mini player
                                  // must not take drags over the page.
                                  // While the Now Playing sheet holds the
                                  // queue, no list drag may collapse the
                                  // player (a short queue's list takes none).
                                  dragEnabled:
                                      (isExpanded ||
                                          !_KeyboardUp.of(sheetContext)) &&
                                      !(npOwnsQueue && showQueueOverlay),
                                  bottomInset: _BottomNavInset.of(sheetContext),
                                  // The tuck gives up only the bar: the
                                  // merged object its nav row, the card all but
                                  // the system inset. The Docked strip fills
                                  // that inset itself (_DockedTuckFill).
                                  bottomInsetGiven: navStyle == null
                                      ? null
                                      : dockedPhone
                                      ? _navHide
                                      : _navHide.drive(
                                          Tween<double>(
                                            begin: 0,
                                            end:
                                                (mergedObject
                                                    ? mergedNavRow
                                                    : _BottomNavInset.of(
                                                            sheetContext,
                                                          ) -
                                                          mediaViewPadding
                                                              .bottom) /
                                                math.max(
                                                  1.0,
                                                  _BottomNavInset.of(
                                                    sheetContext,
                                                  ),
                                                ),
                                          ),
                                        ),
                                  collapsedInsets: dockStyle.isDocked
                                      ? EdgeInsets.zero
                                      : EdgeInsets.fromLTRB(
                                          dockGeometry.side,
                                          dockGeometry.top,
                                          dockGeometry.side +
                                              rightSystemInsetFor(context),
                                          dockGeometry.bottom,
                                        ),
                                  collapsedRadius: dockStyle.isDocked
                                      ? 0
                                      : dockCardRadius,
                                  collapsedBelow: mergedNavRow,
                                  collapsedCard: mergedObject
                                      ? MiniDockCard(
                                          radius: dockCardRadius,
                                          // The page's card under it casts it.
                                          shadow: false,
                                          child: ListenableBuilder(
                                            listenable: Listenable.merge(
                                              <Listenable>[
                                                _dockPresence,
                                                _navHide,
                                              ],
                                            ),
                                            builder: (context, _) => Stack(
                                              children: mergedDockSeparation(
                                                Theme.of(context).colorScheme,
                                                separation: playerSeparation,
                                                radius: dockCardRadius,
                                                playerRow:
                                                    dockGeometry.slotHeight,
                                                both: math.min(
                                                  _dockPresence.value,
                                                  1 - _navHide.value,
                                                ),
                                              ),
                                            ),
                                          ),
                                        )
                                      : null,
                                  // Dismiss the keyboard before the sheet starts
                                  // to move, so the page does not resize mid-drag.
                                  onDragStart: () =>
                                      NavService.dismissKeyboard(context),
                                  onProgressChanged: _handleSheetProgress,
                                  onExpand: () {
                                    // Dismiss the keyboard (e.g. search bar) before expanding
                                    // so the Now Playing screen isn't squished.
                                    NavService.dismissKeyboard(context);
                                    ref
                                        .read(
                                          playerOverlayStackProvider.notifier,
                                        )
                                        .expand();
                                  },
                                  onCollapse: () => ref
                                      .read(playerOverlayStackProvider.notifier)
                                      .collapse(),
                                  onSwipeUp: () =>
                                      NavService.showQueue(context, ref),
                                  miniPlayer: useRailNavigation
                                      ? const SizedBox.shrink()
                                      : _KeyboardFold(
                                          folded:
                                              _KeyboardUp.of(sheetContext) &&
                                              !isExpanded,
                                          instant: pageCardWithPlayer,
                                          child: _MergedRise(
                                            presence: mergedObject
                                                ? _dockPresence
                                                : kAlwaysCompleteAnimation,
                                            rise: dockGeometry.slotHeight,
                                            child: _DockedTuckFill(
                                              tuck: _navHide,
                                              // The home bar, or Android's
                                              // gesture strip when the view
                                              // reports no padding.
                                              extent: dockedPhone
                                                  ? math.max<double>(
                                                      mediaViewPadding.bottom,
                                                      MediaQuery.systemGestureInsetsOf(
                                                        context,
                                                      ).bottom,
                                                    )
                                                  : 0,
                                              child: MiniDockSeam(
                                                merged:
                                                    pageCardWithPlayer ||
                                                    mergedObject,
                                                child: _MiniPlayerStrip(
                                                  playback: playback,
                                                  // Bottom-nav tablets are below
                                                  // 840 dp: never the flat wide
                                                  // strip, skip buttons on the
                                                  // Floating card only.
                                                  flattenWideStyle: false,
                                                  wide: wideDock,
                                                  showSkipButtons:
                                                      wideDock &&
                                                      dockStyle ==
                                                          MiniDockStyle
                                                              .floating,
                                                  enableVerticalExpandGesture:
                                                      false,
                                                  songTitle: songTitle,
                                                  songArtist: songArtistText,
                                                  coverArtId: coverArtId,
                                                  coverArtUrl: coverArtUrl,
                                                  isExternalSource:
                                                      isExternalSource,
                                                  isRadio: playback.isRadioMode,
                                                  radioArtUrl: playback
                                                      .radioStation
                                                      ?.nowPlayingArtUrl,
                                                  dockStyle: dockStyle,
                                                  progressStyle: dockProgress,
                                                  gestureFloor: dockFloor,
                                                  merged: mergedObject,
                                                  onTap: () {
                                                    // Dismiss keyboard before expanding.
                                                    NavService.dismissKeyboard(
                                                      context,
                                                    );
                                                    ref
                                                        .read(
                                                          playerOverlayStackProvider
                                                              .notifier,
                                                        )
                                                        .expand();
                                                  },
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                  // Now Playing reads the live snapshot. The shell's
                                  // deduped `playback` skips seek settlement and
                                  // queue edits, so it must not be passed down.
                                  // Paused under the fullscreen queue (endless title marquee).
                                  fullPlayer: TickerMode(
                                    enabled: !showQueueOverlay || npOwnsQueue,
                                    child: NowPlayingScreen(
                                      innerDrag: _playerInnerDrag,
                                      onHostsQueueChanged:
                                          _handleNpHostsQueueChanged,
                                      onHideQueue: _hideQueueWithAnimation,
                                      onShowQueue: () =>
                                          NavService.showQueue(context, ref),
                                      onCollapse: () => ref
                                          .read(
                                            playerOverlayStackProvider.notifier,
                                          )
                                          .collapse(),
                                      onBackInterceptorChanged:
                                          _setNowPlayingBackInterceptor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (railNowPlayingHost)
                          // The same Positioned type either way, so Now
                          // Playing keeps its state when the panel opens.
                          Positioned.directional(
                            textDirection: Directionality.of(context),
                            start: 0,
                            top: 0,
                            bottom: 0,
                            end: touchPanelOpen ? kTouchSidePanelWidth : 0,
                            // The collapsed player
                            // is slid down by a
                            // paint transform the
                            // Stack does not clip;
                            // keep it out of the
                            // bottom inset.
                            child: ClipRect(
                              child: IgnorePointer(
                                ignoring: !isExpanded,
                                child: ExcludeFocus(
                                  excluding: !isExpanded,
                                  child: AnimatedSlide(
                                    key: const ValueKey<String>(
                                      'railNowPlayingSlide',
                                    ),
                                    duration:
                                        MotionPolicy.of(context).reduceMotion
                                        ? Duration.zero
                                        : const Duration(milliseconds: 280),
                                    curve: Curves.easeOut,
                                    offset: isExpanded
                                        ? Offset.zero
                                        : const Offset(0, 1),
                                    // Stop its tickers (title marquee) while collapsed off
                                    // screen; the floating queue panel leaves it visible.
                                    child: TickerMode(
                                      enabled: isExpanded,
                                      child: NowPlayingScreen(
                                        wideEmbeddedMode: true,
                                        compactWideLandscapeMode:
                                            useCompactWideLandscape,
                                        sheetProgress: _playerSheetProgress,
                                        artworkFailedKey:
                                            _nowPlayingArtworkFailedKey,
                                        onShowQueue: () => unawaited(
                                          _showTouchQueue(
                                            touchSidePanel &&
                                                sidePanelTab != 'queue',
                                          ),
                                        ),
                                        onCollapse: () => ref
                                            .read(
                                              playerOverlayStackProvider
                                                  .notifier,
                                            )
                                            .collapse(),
                                        onBackInterceptorChanged:
                                            _setNowPlayingBackInterceptor,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (touchPanelOpen)
                          Positioned.directional(
                            textDirection: Directionality.of(context),
                            top: 0,
                            bottom: 0,
                            end: 0,
                            width: kTouchSidePanelWidth,
                            child: SafeArea(
                              top: false,
                              bottom: false,
                              // The panel's own Material runs under the top
                              // and bottom insets; only the hardware edge
                              // (notch, camera) is kept clear.
                              left:
                                  Directionality.of(context) ==
                                  TextDirection.rtl,
                              right:
                                  Directionality.of(context) ==
                                  TextDirection.ltr,
                              child: _SidePanel(
                                tab: sidePanelTab,
                                onTab: (tab) => unawaited(
                                  _writeSidePanel(
                                    (dao) =>
                                        dao.updateDesktopSidePanel(tab: tab),
                                  ),
                                ),
                                onClose: _hideQueueWithAnimation,
                              ),
                            ),
                          )
                        else if (railNowPlayingHost && showQueueOverlay)
                          Positioned.fill(
                            // The rail layout is >= 840 px wide: the desktop
                            // floating panel; the strip is faded under Now
                            // Playing, so no inset.
                            child: _QueueOverlay(
                              key: _queueOverlayKey,
                              floatingWindow: true,
                              onDismiss: _handleQueueOverlayDismissed,
                            ),
                          ),
                        if (useSideStripNav)
                          // The strip is hardware: the pill sits on the
                          // side that has the inset, whatever the text
                          // direction, below the status icons.
                          Positioned.fill(
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                // The keyboard shrinks this body and the mini
                                // player rides above it, like on a phone,
                                // where the keyboard covers the bar. The pill
                                // goes while it cannot fit beside the player.
                                final pillTop =
                                    mediaViewPadding.top +
                                    kSideStripStatusReserve;
                                final free =
                                    constraints.maxHeight -
                                    (showPlayer ? dockGeometry.slotHeight : 0);
                                if (pillTop + kSideStripPillHeight > free) {
                                  return const SizedBox.shrink();
                                }
                                return Align(
                                  alignment: stripOnRight
                                      ? Alignment.topRight
                                      : Alignment.topLeft,
                                  child: Padding(
                                    padding: EdgeInsets.only(top: pillTop),
                                    child: SizedBox(
                                      width: sideStripInset,
                                      child: FocusTraversalOrder(
                                        order: const NumericFocusOrder(30),
                                        child: _BottomNavReveal(
                                          progress: _playerSheetProgress,
                                          enabled: showPlayer,
                                          child: Center(
                                            child: Material(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .surfaceContainerHigh,
                                              shape: const StadiumBorder(),
                                              child: SizedBox(
                                                width: math.min(
                                                  56,
                                                  sideStripInset - 4,
                                                ),
                                                height: kSideStripPillHeight,
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        vertical: 4,
                                                      ),
                                                  child: _CompactIconRail(
                                                    destinations:
                                                        railDestinations,
                                                    selectedIndex:
                                                        selectedIndex,
                                                    onDestinationSelected:
                                                        onDestinationSelected,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        if (showPlayer &&
                            !useDesktopShell &&
                            showQueueOverlay &&
                            !npOwnsQueue &&
                            !useRailNavigation)
                          Positioned.fill(
                            left: 0,
                            child: FocusTraversalOrder(
                              order: const NumericFocusOrder(10),
                              child: _QueueOverlay(
                                key: _queueOverlayKey,
                                onDismiss: _handleQueueOverlayDismissed,
                              ),
                            ),
                          ),
                        // Stays mounted, under the notice scope, so a chosen row's
                        // action keeps a live context after the overlay closes.
                        Positioned(
                          width: 0,
                          height: 0,
                          child: SizedBox.shrink(key: _quickSearchOpenKey),
                        ),
                        if (_showQuickSearchOverlay &&
                            adaptiveInputPolicy.enableDesktopCommandShortcuts)
                          Positioned.fill(
                            child: _DesktopQuickSearchOverlay(
                              controller: _quickSearchController,
                              focusNode: _quickSearchFocusNode,
                              onDismiss: _closeQuickSearchOverlay,
                              onOpen: _openQuickSearchHit,
                              onSubmitted: submitQuickSearch,
                            ),
                          ),
                        if (desktopWindowModeInvalid)
                          Positioned.fill(
                            child: _DesktopWindowTransitionGate(
                              mode: isMiniPlayerMode
                                  ? DesktopWindowMode.miniPlayer
                                  : DesktopWindowMode.desktop,
                              request: desktopWindowTransition,
                            ),
                          ),
                        // Built under the bottom-nav inset scope, which the notice reads.
                        Builder(
                          builder: (context) => AnimatedBuilder(
                            // The merged object's height follows its arrival
                            // and the Hide on Scroll tuck.
                            animation: Listenable.merge(<Listenable>[
                              _dockPresence,
                              _navHide,
                            ]),
                            builder: (context, _) => AppNoticeHost(
                              controller: _appNoticeController,
                              topOffset: 12,
                              // Desktop pages put their titles and actions at
                              // the top; rest notices above the player bar.
                              // A phone rests them 8 above the dock (or the
                              // navigation bar when nothing plays); the
                              // expanded player covers both, so top.
                              bottomOffset: useDesktopShell
                                  ? (!isMiniPlayerMode
                                        // The bar slides away under the stage,
                                        // so notices rest at the window bottom.
                                        ? (desktopStage != null
                                                  ? 0
                                                  : DesktopPlaybackProgress.playerHeight(
                                                      context,
                                                    )) +
                                              12
                                        : null)
                                  : hasBottomNav && !(showPlayer && isExpanded)
                                  ? _BottomNavInset.of(context) +
                                        // Card and Docked strip rest on the
                                        // system inset once tucked.
                                        (!mergedObject
                                            ? ((dockedPhone
                                                          ? mediaViewPadding
                                                                .bottom
                                                          // The keyboard
                                                          // zeroes the inset.
                                                          : math.min(
                                                              mediaViewPadding
                                                                  .bottom,
                                                              _BottomNavInset.of(
                                                                context,
                                                              ),
                                                            )) -
                                                      _BottomNavInset.of(
                                                        context,
                                                      )) *
                                                  _navHide.value
                                            : 0) +
                                        (mergedObject
                                            ? _dockPresence.value *
                                                  (dockGeometry.slotHeight -
                                                      mergedNavRow *
                                                          _navHide.value)
                                            : showPlayer && touchDock
                                            ? dockGeometry.slotHeight -
                                                  dockGeometry.top
                                            : 0) +
                                        8
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  bottomNavigationBar:
                      useDesktopShell || useRailNavigation || useSideStripNav
                      ? null
                      : _BottomNavReveal(
                          progress: _playerSheetProgress,
                          enabled: showPlayer,
                          scrollHide: navStyle == null ? null : _navHide,
                          // Merged: the capsule closes over the bar, which
                          // therefore stays put.
                          scrollSlides: !mergedObject,
                          // Merged: the object's surface is the capsule, so
                          // the bar paints no card of its own.
                          child: MiniDockSeam(
                            merged: mergedObject,
                            child: ShellNavBar(
                              style: navStyle,
                              shape: ref.watch(miniPlayerArtShapeProvider),
                              labels: navLabels,
                              merged: mergedObject,
                              collapse: mergedObject ? _navHide : null,
                              surfaceRadius: dockCardRadius,
                              playerRow: dockGeometry.slotHeight,
                              presence: _dockPresence,
                              selectedIndex: selectedIndex,
                              onSelected: onDestinationSelected,
                              destinations: <NavigationDestination>[
                                for (var i = 0; i < 4; i++)
                                  NavigationDestination(
                                    icon: Icon(railDestinations[i].icon),
                                    selectedIcon: Icon(
                                      railDestinations[i].selectedIcon,
                                    ),
                                    label: railDestinations[i].label,
                                  ),
                              ],
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final activeHome = HomeActivityScope(
      active:
          navigationShell.currentIndex == ShellBranch.home.index &&
          (ModalRoute.of(context)?.isCurrent ?? true),
      child: shell,
    );

    // Install/remove the global hardware-keyboard handler based on policy.
    if (adaptiveInputPolicy.enableDesktopCommandShortcuts ||
        adaptiveInputPolicy.enableEscapeOverlayPriority) {
      _installGlobalKeyHandler();
    } else {
      _removeGlobalKeyHandler();
    }

    // Above the Scaffold, which removes the keyboard inset from its body.
    final activeShell = _KeyboardUpScope(child: activeHome);

    if (!adaptiveInputPolicy.enableDeterministicTraversal) {
      return activeShell;
    }

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Focus(
        focusNode: _shellFocusNode,
        autofocus: true,
        child: activeShell,
      ),
    );
  }
}

/// The playback snapshot as the shell sees it: equal when everything except
/// the queue order is unchanged.
@immutable
class _ShellPlayback {
  const new(this.snapshot);

  final PlaybackSnapshot snapshot;

  @override
  bool operator ==(Object other) {
    if (other is! _ShellPlayback) return false;
    final a = snapshot;
    final b = other.snapshot;
    return identical(a, b) ||
        (a.currentSongId == b.currentSongId &&
            a.currentIndex == b.currentIndex &&
            a.playing == b.playing &&
            a.processingState == b.processingState &&
            a.duration == b.duration &&
            a.shuffleMode == b.shuffleMode &&
            a.repeatMode == b.repeatMode &&
            a.isCurrentSongLiked == b.isCurrentSongLiked &&
            identical(a.radioStation, b.radioStation) &&
            a.isLoading == b.isLoading &&
            a.hasPendingLogicalQueue == b.hasPendingLogicalQueue &&
            a.pendingQueueIndex == b.pendingQueueIndex &&
            a.loadingSongId == b.loadingSongId &&
            a.lastFailedSongId == b.lastFailedSongId &&
            a.queueSongIds.isEmpty == b.queueSongIds.isEmpty);
  }

  @override
  int get hashCode => Object.hash(
    snapshot.currentSongId,
    snapshot.currentIndex,
    snapshot.playing,
    snapshot.processingState,
    snapshot.isLoading,
  );
}

/// Hosts the desktop workspace, hiding it while Mini Player is shown.
///
/// The workspace stays mounted so the navigation shell keeps every tab's
/// pages and their state. Hidden, it neither paints, animates, takes focus
/// nor counts as active, and it is laid out at the last Desktop View size so
/// the small Mini Player window does not squeeze it. The widget structure is
/// identical in both states so switching never remounts the workspace.
class _HiddenWorkspaceLayer extends StatelessWidget {
  const new({
    required this.hidden,
    required this.desktopViewSize,
    required this.child,
    super.key,
  });

  final bool hidden;
  final Size desktopViewSize;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final active = !hidden && HomeActivityScope.of(context);
    return Offstage(
      offstage: hidden,
      child: TickerMode(
        enabled: !hidden,
        child: ExcludeFocus(
          excluding: hidden,
          child: HomeActivityScope(
            active: active,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: hidden ? desktopViewSize.width : null,
              maxWidth: hidden ? desktopViewSize.width : null,
              minHeight: hidden ? desktopViewSize.height : null,
              maxHeight: hidden ? desktopViewSize.height : null,
              child: MediaQuery(
                data: hidden
                    ? mediaQuery.copyWith(size: desktopViewSize)
                    : mediaQuery,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The side rail's background. In compact wide it fades to transparent as the
/// player opens, so the full-screen Now Playing backdrop shows behind it.
class _RailSurface extends StatelessWidget {
  const new({required this.progress, required this.child});

  final ValueNotifier<double>? progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerLow;
    final progress = this.progress;
    if (progress == null) return Material(color: color, child: child);
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      child: child,
      builder: (context, value, child) => Material(
        key: const ValueKey<String>('compactWideRailSurface'),
        color: Color.lerp(color, color.withAlpha(0), value),
        child: child,
      ),
    );
  }
}
