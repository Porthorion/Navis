part of 'app_shell.dart';

class _DesktopWorkspace extends StatefulWidget {
  const new({
    required this.sidebarWidth,
    required this.navbarStyle,
    required this.navbarAutohide,
    required this.expandRequestNotifier,
    required this.selectedIndex,
    required this.destinations,
    required this.showPlayer,
    required this.showQueueOverlay,
    required this.hasPlayerOverlay,
    required this.navigationShell,
    required this.playback,
    required this.songTitle,
    required this.songArtist,
    required this.songArtists,
    required this.artistId,
    required this.albumId,
    required this.coverArtId,
    required this.coverArtUrl,
    required this.isExternalSource,
    required this.onDestinationSelected,
    required this.showLibrarySubNavigation,
    required this.librarySectionsFit,
    required this.allowScrollableRail,
    required this.selectedLibrarySection,
    required this.visibleLibrarySections,
    required this.onLibrarySectionSelected,
    required this.onToggleQueue,
    required this.onDismissQueue,
    required this.queueToggleFocusNode,
    required this.sidePanelTab,
    required this.dockedSidePanelTab,
    required this.shownSidePanelTab,
    required this.onSidePanelTab,
    required this.onToggleInfo,
    required this.onCloseDockedSidePanel,
    required this.stage,
    required this.onOpenStage,
    required this.onOpenStageOnLyrics,
    this.onToggleAutohide,
    this.onSystemBack,
  });

  final double sidebarWidth;
  final String navbarStyle;
  final bool navbarAutohide;
  final ValueNotifier<int> expandRequestNotifier;
  final int selectedIndex;
  final List<_ShellDestination> destinations;
  final bool showPlayer;
  final bool showQueueOverlay;
  final bool hasPlayerOverlay;
  final StatefulNavigationShell navigationShell;
  final PlaybackSnapshot playback;
  final String? songTitle;
  final String? songArtist;
  final List<ArtistRef>? songArtists;
  final String? artistId;
  final String? albumId;
  final String? coverArtId;
  final String? coverArtUrl;
  final bool isExternalSource;
  final ValueChanged<int> onDestinationSelected;
  final bool showLibrarySubNavigation;
  final ValueNotifier<bool> librarySectionsFit;
  final bool allowScrollableRail;
  final LibrarySection? selectedLibrarySection;
  final List<LibrarySection> visibleLibrarySections;
  final ValueChanged<LibrarySection> onLibrarySectionSelected;
  final VoidCallback onToggleQueue;
  final VoidCallback onDismissQueue;
  final FocusNode queueToggleFocusNode;

  /// The persisted tab, which the below-1200 overlay shows.
  final String sidePanelTab;

  /// The tab of the panel docked beside the page, or null when none is.
  final String? dockedSidePanelTab;

  /// The tab on screen (docked or overlay), or null: lights the bar button.
  final String? shownSidePanelTab;
  final ValueChanged<String> onSidePanelTab;
  final VoidCallback onToggleInfo;
  final VoidCallback onCloseDockedSidePanel;

  /// The desktop Now Playing stage (built by the shell), or null when closed.
  /// While it shows, the bar slides away and the stage takes its height.
  final Widget? stage;
  final VoidCallback onOpenStage;
  final VoidCallback onOpenStageOnLyrics;
  final VoidCallback? onToggleAutohide;
  final VoidCallback? onSystemBack;

  @override
  State<_DesktopWorkspace> createState() => _DesktopWorkspaceState();
}

class _DesktopWorkspaceState extends State<_DesktopWorkspace> {
  final _barKey = GlobalKey();

  // Opening is a little slower than closing; both ease out.
  static const Duration _openDuration = Duration(milliseconds: 220);
  static const Duration _closeDuration = Duration(milliseconds: 180);
  static const Duration _animDuration = Duration(milliseconds: 280);
  static const Curve _animCurve = Curves.easeOutCubic;
  // Hover intent: the pointer must rest on the strip this long before the
  // rail opens, so crossing it on the way elsewhere does nothing.
  static const Duration _openDelay = Duration(milliseconds: 120);
  static const double _collapsedWidth = 72;
  static const Duration _collapseDelay = Duration(milliseconds: 500);
  static const Duration _navExpandHoldDuration = Duration(milliseconds: 1600);

  bool _sidebarVisible = true;
  bool _mouseIsOverSidebar = false;
  Timer? _collapseTimer;
  Timer? _openTimer;
  int _lastExpandRequest = 0;

  @override
  void initState() {
    super.initState();
    _sidebarVisible = !widget.navbarAutohide;
    _lastExpandRequest = widget.expandRequestNotifier.value;
    widget.expandRequestNotifier.addListener(_onExpandRequest);
  }

  @override
  void didUpdateWidget(_DesktopWorkspace old) {
    super.didUpdateWidget(old);
    if (old.expandRequestNotifier != widget.expandRequestNotifier) {
      old.expandRequestNotifier.removeListener(_onExpandRequest);
      widget.expandRequestNotifier.addListener(_onExpandRequest);
      _lastExpandRequest = widget.expandRequestNotifier.value;
    }
    if (!widget.navbarAutohide) {
      _collapseTimer?.cancel();
      _openTimer?.cancel();
      // The overlay's MouseRegion unmounts without an exit event; forget the
      // pointer so turning auto-hide on again collapses the rail.
      _mouseIsOverSidebar = false;
      if (!_sidebarVisible) {
        _setSidebarVisible(true);
      }
    } else if (!old.navbarAutohide && widget.navbarAutohide) {
      if (!_mouseIsOverSidebar) {
        _scheduleCollapse();
      }
    }
  }

  @override
  void dispose() {
    widget.expandRequestNotifier.removeListener(_onExpandRequest);
    _collapseTimer?.cancel();
    _openTimer?.cancel();
    super.dispose();
  }

  void _onExpandRequest() {
    if (!widget.navbarAutohide) return;
    final current = widget.expandRequestNotifier.value;
    if (current == _lastExpandRequest) return;
    _lastExpandRequest = current;
    _collapseTimer?.cancel();
    if (!mounted) return;
    _setSidebarVisible(true);
    _collapseTimer = Timer(_navExpandHoldDuration, () {
      if (!mounted || _mouseIsOverSidebar) return;
      _setSidebarVisible(false);
    });
  }

  void _setSidebarVisible(bool visible) {
    _openTimer?.cancel();
    setState(() => _sidebarVisible = visible);
  }

  /// Auto-hide closes the overlay as soon as a destination or library section
  /// is chosen, even while the pointer is still over it.
  void _closeAfterSelection() {
    if (!widget.navbarAutohide) return;
    _collapseTimer?.cancel();
    _mouseIsOverSidebar = false;
    if (_sidebarVisible) _setSidebarVisible(false);
  }

  void _onMouseEnterSidebar(PointerEnterEvent _) {
    if (!widget.navbarAutohide) return;
    _collapseTimer?.cancel();
    _mouseIsOverSidebar = true;
    if (!mounted || _sidebarVisible) return;
    _openTimer?.cancel();
    _openTimer = Timer(_openDelay, () {
      if (mounted && _mouseIsOverSidebar) _setSidebarVisible(true);
    });
  }

  void _onMouseExitSidebar(PointerExitEvent _) {
    if (!widget.navbarAutohide) return;
    _mouseIsOverSidebar = false;
    _openTimer?.cancel();
    _scheduleCollapse();
  }

  void _scheduleCollapse() {
    _collapseTimer?.cancel();
    _collapseTimer = Timer(_collapseDelay, () {
      if (!mounted || _mouseIsOverSidebar) return;
      _setSidebarVisible(false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final autohide = widget.navbarAutohide;
    // Under auto-hide the rail is always laid out expanded and clipped to the
    // 72 px strip while closed, so icons never move between the two states.
    // The stored style is only icons or not: `comfortable` (the retired Large
    // style) reads as Default.
    final sidebarIconsOnly = widget.navbarStyle == 'icons';
    final peekStrip = autohide && !sidebarIconsOnly;
    final effectiveNavbarStyle = sidebarIconsOnly ? 'icons' : 'compact';
    final effectiveSidebarWidth = sidebarIconsOnly
        ? _collapsedWidth
        : widget.sidebarWidth;
    // Pages only ever see the collapsed rail under auto-hide, so hovering it
    // open never reflows them.
    final pagesIconsOnly = widget.navbarStyle == 'icons' || autohide;

    final oled = NavisColorStyleData.of(context).oled;
    final sidebarContent = Material(
      // OLED chrome is true black; the separator below carries the edge.
      color: oled ? colors.surface : colors.surfaceContainerLow,
      child: SafeArea(
        child: SizedBox(
          key: const ValueKey<String>('desktopSidebarRegion'),
          width: effectiveSidebarWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            // Laid out at the target width and clipped by the animated region,
            // so a width change (setting, 1100 crossing) slides the rows in or
            // out instead of squeezing them into an overflow.
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: effectiveSidebarWidth - 24,
                maxWidth: effectiveSidebarWidth - 24,
                child: _RailSidebar(
                  navbarStyle: effectiveNavbarStyle,
                  selectedIndex: widget.selectedIndex,
                  onDestinationSelected: (index) {
                    widget.onDestinationSelected(index);
                    // After the callback: it also raises the expand request
                    // that keyboard navigation uses to flash the rail open.
                    _closeAfterSelection();
                  },
                  destinations: widget.destinations,
                  // Auto-hide leaves the section links to the Library page, so
                  // the tiles below them never move.
                  showLibrarySubNavigation:
                      widget.showLibrarySubNavigation && !autohide,
                  peekStrip: peekStrip,
                  peekCollapsed: !_sidebarVisible,
                  allowScrollableRail: widget.allowScrollableRail,
                  selectedLibrarySection: widget.selectedLibrarySection,
                  visibleLibrarySections: widget.visibleLibrarySections,
                  onLibrarySectionSelected: (section) {
                    widget.onLibrarySectionSelected(section);
                    _closeAfterSelection();
                  },
                  navbarAutohide: widget.navbarAutohide,
                  onToggleAutohide: widget.onToggleAutohide,
                  librarySectionsFit: widget.librarySectionsFit,
                  showHistoryControls: true,
                  showPlaylists: true,
                  onPlaylistOpened: _closeAfterSelection,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Column(
      children: <Widget>[
        Expanded(
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: Row(
                  children: <Widget>[
                    if (autohide)
                      const SizedBox(width: _collapsedWidth)
                    else
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(10),
                        child: AnimatedContainer(
                          duration: MotionPolicy.of(context).reduceMotion
                              ? Duration.zero
                              : _animDuration,
                          curve: _animCurve,
                          width: effectiveSidebarWidth,
                          child: sidebarContent,
                        ),
                      ),
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: colors.outlineVariant.withValues(alpha: 0.35),
                    ),
                    Expanded(
                      child: FocusTraversalOrder(
                        order: const NumericFocusOrder(20),
                        child: SafeArea(
                          left: false,
                          top: false,
                          right: false,
                          child: NavigatorPopHandler<Object?>(
                            enabled: true,
                            onPopWithResult: (result) {
                              if (widget.hasPlayerOverlay) {
                                widget.onSystemBack?.call();
                                return;
                              }
                              final router = GoRouter.of(context);
                              if (!router.canPop()) {
                                return;
                              }
                              NavService.clearExitPrompt();
                              router.pop(result);
                            },
                            child: Stack(
                              children: <Widget>[
                                Positioned.fill(
                                  child: DesktopNavigationPresentationScope(
                                    iconsOnly: pagesIconsOnly,
                                    // The sidebar glyph is the only one on
                                    // screen: page headers keep their empty
                                    // reserve. Auto-hide's 72 px strip clips
                                    // the Settings-tile glyph, so there the
                                    // headers keep theirs.
                                    child: peekStrip
                                        ? widget.navigationShell
                                        : OfflineGlyphScope(
                                            offline: false,
                                            child: widget.navigationShell,
                                          ),
                                  ),
                                ),
                                Positioned.fill(
                                  child: AnimatedSwitcher(
                                    duration: MotionPolicy.of(context).surface,
                                    // The outgoing stage fades inert.
                                    transitionBuilder: (child, animation) =>
                                        AnimatedBuilder(
                                          animation: animation,
                                          builder: (context, _) {
                                            final out =
                                                animation.status ==
                                                AnimationStatus.reverse;
                                            return IgnorePointer(
                                              ignoring: out,
                                              child: ExcludeFocus(
                                                excluding: out,
                                                child: FadeTransition(
                                                  opacity: animation,
                                                  child: child,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                    child:
                                        widget.stage ?? const SizedBox.shrink(),
                                  ),
                                ),
                                if (widget.showPlayer &&
                                    widget.showQueueOverlay)
                                  Positioned.fill(
                                    child: FocusTraversalOrder(
                                      order: const NumericFocusOrder(5),
                                      // Below 1200 the panel is the one
                                      // queue surface: a scrim that closes
                                      // it and the same panel as docked.
                                      child: FocusScope(
                                        autofocus: true,
                                        child: Stack(
                                          children: <Widget>[
                                            Positioned.fill(
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTap: widget.onDismissQueue,
                                                child: ColoredBox(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.32),
                                                ),
                                              ),
                                            ),
                                            Align(
                                              alignment: AlignmentDirectional
                                                  .centerEnd,
                                              child: SizedBox(
                                                width: kDesktopSidePanelWidth,
                                                child: _SidePanel(
                                                  tab: widget.sidePanelTab,
                                                  onTab: widget.onSidePanelTab,
                                                  onClose:
                                                      widget.onDismissQueue,
                                                  elevation: 14,
                                                ),
                                              ),
                                            ),
                                          ],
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
                    if (widget.dockedSidePanelTab != null)
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(25),
                        child: SizedBox(
                          width: kDesktopSidePanelWidth,
                          child: _SidePanel(
                            tab: widget.dockedSidePanelTab!,
                            onTab: widget.onSidePanelTab,
                            onClose: widget.onCloseDockedSidePanel,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (autohide)
                // The one rail instance floats over the page; the Row above
                // only reserves its collapsed slot.
                // ponytail: Positioned(left: 0), Alignment.centerLeft and the
                // Offset(6, 0) shadow are LTR-only; fix when an RTL locale lands.
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: FocusTraversalOrder(
                    order: const NumericFocusOrder(10),
                    child: MouseRegion(
                      onEnter: _onMouseEnterSidebar,
                      onExit: _onMouseExitSidebar,
                      child: AnimatedContainer(
                        key: const ValueKey<String>('desktopAutohideRail'),
                        duration: MotionPolicy.of(context).reduceMotion
                            ? Duration.zero
                            : _sidebarVisible
                            ? _openDuration
                            : _closeDuration,
                        curve: _animCurve,
                        width: _sidebarVisible
                            ? effectiveSidebarWidth
                            : _collapsedWidth,
                        decoration: BoxDecoration(
                          boxShadow: NavisColorStyleData.of(context)
                              .shadows(FlatArea.surfaces, <BoxShadow>[
                                BoxShadow(
                                  color: colors.shadow.withValues(
                                    alpha: _sidebarVisible ? 0.32 : 0,
                                  ),
                                  blurRadius: 24,
                                  offset: const Offset(6, 0),
                                ),
                              ]),
                        ),
                        clipBehavior: Clip.hardEdge,
                        // Laid out at the full width the whole time: the
                        // animated width only clips it, so the rail slides in
                        // and out instead of squeezing its labels.
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: effectiveSidebarWidth,
                          maxWidth: effectiveSidebarWidth,
                          child: sidebarContent,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        FocusTraversalOrder(
          order: const NumericFocusOrder(30),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: widget.stage != null ? 0 : 1),
            duration: MotionPolicy.of(context).surface,
            builder: (context, t, bar) {
              // Fully hidden: unmounted, so it has no semantics or focus.
              if (t == 0) return const SizedBox.shrink();
              if (t == 1) return bar!;
              // Slides down while its box shrinks, so the stage grows into
              // the freed height; no focus lands on a moving bar.
              return ExcludeFocus(
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: t,
                    child: FractionalTranslation(
                      translation: Offset(0, 1 - t),
                      child: Opacity(opacity: t, child: bar),
                    ),
                  ),
                ),
              );
            },
            // The key keeps the bar's State when t reaches 1 and the wrapper
            // above goes away.
            child: _DesktopPlayerBar(
              key: _barKey,
              playback: widget.playback,
              songTitle: widget.songTitle,
              songArtist: widget.songArtist,
              songArtists: widget.songArtists,
              artistId: widget.artistId,
              albumId: widget.albumId,
              coverArtId: widget.coverArtId,
              coverArtUrl: widget.playback.isRadioMode
                  ? widget.playback.radioStation?.nowPlayingArtUrl
                  : widget.coverArtUrl,
              isExternalSource: widget.isExternalSource,
              onToggleQueue: widget.onToggleQueue,
              onToggleInfo: widget.onToggleInfo,
              sidePanelTab: widget.shownSidePanelTab,
              queueToggleFocusNode: widget.queueToggleFocusNode,
              lyricsActive: false,
              onToggleLyrics: widget.onOpenStageOnLyrics,
              onOpenNowPlaying: widget.onOpenStage,
            ),
          ),
        ),
      ],
    );
  }
}
