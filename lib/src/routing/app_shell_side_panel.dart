part of 'app_shell.dart';

/// The Queue · Info panel (S4): docked beside the page from
/// [kSidePanelDockWidth] on desktop (unless the style is Floating), a
/// scrim-backed overlay below it or when Floating.
///
/// One widget for every host; the host owns the width, the scrim and the
/// persisted tab. [elevation] is 0 when docked, 14 as an overlay.
class _SidePanel extends StatefulWidget {
  const new({
    required this.tab,
    required this.onTab,
    required this.onClose,
    this.elevation = 0,
  });

  final String tab;
  final ValueChanged<String> onTab;
  final VoidCallback onClose;
  final double elevation;

  @override
  State<_SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<_SidePanel> {
  // Kept across tab switches so the Queue tab keeps its scroll position.
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final motion = MotionPolicy.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final oled = NavisColorStyleData.of(context).oled;
    final isQueue = widget.tab != 'info';
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: motion.track,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          // Slides in from the end edge; reduced motion only fades.
          offset: Offset(
            motion.reduceMotion ? 0 : (rtl ? -1 : 1) * (1 - t) * 24,
            0,
          ),
          child: child,
        ),
      ),
      child: Material(
        key: const ValueKey<String>('sidePanel'),
        color: oled ? colors.surface : colors.surfaceContainerLow,
        elevation: widget.elevation,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
          ),
          // Touch hosts run the panel under the system bars; desktop has no
          // insets, so this is a no-op there.
          child: SafeArea(
            left: false,
            right: false,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: <ButtonSegment<String>>[
                            ButtonSegment<String>(
                              value: 'queue',
                              label: KeyedSubtree(
                                key: const ValueKey<String>(
                                  'sidePanelTab-queue',
                                ),
                                // Scales to the segment at large text
                                // instead of ellipsizing (R7).
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(l10n.queueTitle),
                                ),
                              ),
                            ),
                            ButtonSegment<String>(
                              value: 'info',
                              label: KeyedSubtree(
                                key: const ValueKey<String>(
                                  'sidePanelTab-info',
                                ),
                                // Scales to the segment at large text
                                // instead of ellipsizing (R7).
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(l10n.sidePanelInfoTab),
                                ),
                              ),
                            ),
                          ],
                          selected: <String>{if (isQueue) 'queue' else 'info'},
                          onSelectionChanged: (s) => widget.onTab(s.first),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey<String>('sidePanelClose'),
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonTooltip,
                        icon: const Icon(Icons.close),
                        onPressed: widget.onClose,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: isQueue
                      ? QueueSheet(
                          scrollController: _scrollController,
                          embeddedMode: true,
                          showCloseButton: false,
                          onClose: widget.onClose,
                        )
                      : NowPlayingInfoSidePanel(
                          onOpenQueue: () => widget.onTab('queue'),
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
