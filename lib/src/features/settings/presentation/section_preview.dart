import 'dart:math' as math;

import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Height of the stage in the pinned preview frame.
const double kSectionPreviewBandHeight = 188;

/// The phone band's extra zone under the stage, where the dashes sit.
const double kSectionDashZone = 20;

/// The most sections a phone band shows as dashes: at a 320 dp phone the row
/// is 288 dp, the active dash takes flex 2 and gaps are 4 dp, so
/// (288 - 16) / 6 ~ 45 dp keeps every dash 44 dp wide. More sections use the
/// tab strip.
const int kMaxSectionDashes = 5;

/// The tab strip's height in the band on wider windows (what the Material
/// tab bar asks for, so it is never a second literal).
final double _kTabStripHeight = const TabBar(tabs: <Widget>[])
    .preferredSize
    .height;

/// Space above the preview column: where the first option's heading text
/// starts (its heading's top padding), so the frame lines up with the first
/// option row instead of the scroll view's top.
const double kSectionPreviewColumnTop = kAppearanceHeadingTop;

/// Below this body height the page is a plain list: a frame would take too
/// much of a landscape phone or a small desktop window.
const double kSectionPreviewMinBodyHeight = 564;

/// The section whose stage the frame shows, from layout and scroll numbers.
///
/// `headings[i]` is section i's heading-row top measured from the list start
/// under the frame, so the frame's edge is 0 in the band and the column.
/// `visibleExtent` is the viewport below the band (S2d's floating dock will
/// subtract its obstruction here). Rules, first match wins:
/// 1. `held` (an indicator tap or a touch that cannot scroll), clamped.
/// 2. A page that does not scroll shows the first section.
/// 3. At the end (including a bounce past it) the last section whose heading
///    has `minVisible` showing, never above rule 4's section: the last
///    section is reachable although its heading never reaches the edge.
/// 4. Otherwise the last heading at or above the edge; the first under
///    overscroll.
int sectionPreviewAt({
  required List<double> headings,
  required double scroll,
  required double maxScroll,
  required double visibleExtent,
  int? held,
  double minVisible = 48,
}) {
  const eps = 0.5;
  final last = headings.length - 1;
  if (last < 0) return 0;
  if (held != null) return held < 0 ? 0 : (held > last ? last : held);
  if (maxScroll <= eps) return 0;
  var atEdge = 0;
  for (var i = 1; i <= last; i++) {
    if (headings[i] - scroll <= eps) atEdge = i;
  }
  if (scroll < maxScroll - eps) return atEdge;
  var visible = 0;
  for (var i = 1; i <= last; i++) {
    if (headings[i] - scroll + minVisible <= visibleExtent) visible = i;
  }
  return visible > atEdge ? visible : atEdge;
}

/// One section of a [SectionPreviewScrollView]: its [label] in the frame, the
/// [stage] shown while it is current and the heading and rows in [children].
/// Sections whose stages share a runtime type share one surface.
class PreviewSection {
  const new({required this.label, required this.stage, required this.children});

  final String label;
  final Widget stage;
  final List<Widget> children;
}

/// The gap between the options and the preview column. The options' own gutter
/// sits inside their box, so the visible gap is [kSettingsPaneGap].
double _previewGap(BuildContext context) =>
    math.max(0, kSettingsPaneGap - AppearanceLayout.gutterOf(context));

/// Width of the options column of a [SectionPreviewScrollView] [page] wide:
/// the page measure, less the preview column and its gap beside it; all of
/// [page] outside the Settings pane.
double sectionPreviewOptionsWidth(BuildContext context, double page) {
  final pane = SettingsPaneScope.maybeOf(context);
  if (pane == null) return page;
  final beside = pane.previewColumn == null
      ? 0
      : _previewGap(context) + pane.previewColumn!;
  return math.min(kSettingsPageMeasure, page - beside);
}

/// A scroll view with one preview frame pinned above its sections. The frame
/// shows the stage of the section [sectionPreviewAt] picks and fades to the
/// next one when it changes.
///
/// In two-pane Settings with room ([SettingsPaneScope.previewColumn]) the frame
/// is a column beside the scroll view instead, at its natural height
/// ([kSettingsPreviewColumnHeight]), and the scroll view has no band to
/// reserve.
class SectionPreviewScrollView extends StatefulWidget {
  const new({required this.sections, this.scrollCacheExtent, super.key});

  final List<PreviewSection> sections;

  /// How far past the viewport sections are built. A page a search result
  /// opens at one of its rows sets it wide, so that row is built to scroll to.
  final ScrollCacheExtent? scrollCacheExtent;

  @override
  State<SectionPreviewScrollView> createState() =>
      _SectionPreviewScrollViewState();
}

class _SectionPreviewScrollViewState extends State<SectionPreviewScrollView> {
  final ScrollController _controller = ScrollController();
  // One scroll view, whichever layout holds it: crossing the band/column line
  // moves it (and its offset) instead of attaching the controller twice.
  final GlobalKey _scrollKey = GlobalKey();
  List<GlobalKey> _keys = const <GlobalKey>[];
  List<double>? _lastHeadings;
  // The section a touch or an indicator tap pinned until the next scroll.
  int? _held;
  // A jump animation is running: its own scroll must not clear [_held].
  // [_jump] numbers the jumps, so a retargeted one leaves the flag alone.
  bool _jumping = false;
  int _jump = 0;
  // Where the list starts under the frame: the band's height, 0 in a column.
  double _bandExtent = 0;
  // Phone band: dashes; wider bands: tabs; column: the list below the frame.
  bool _dashes = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _activeSection({required double band}) {
    final position = _controller.hasClients ? _controller.position : null;
    final measured = position != null && position.hasContentDimensions;
    final headings = _readHeadings(bandHeight: band);
    // Unreadable while the sections remount (a new count): the scroll range
    // is still the old one, so nothing may count as scrolled to the end.
    if (headings == null) {
      return (_held ?? 0).clamp(0, widget.sections.length - 1);
    }
    return sectionPreviewAt(
      headings: headings,
      scroll: measured ? position.pixels : 0,
      maxScroll: measured ? position.maxScrollExtent : 0,
      visibleExtent: measured ? position.viewportDimension - band : 0,
      held: _held,
    );
  }

  /// A pointer-down or focus in section [i] pins it: always on a page that
  /// does not scroll, otherwise only in the active section, so touching
  /// another section at the start of a drag changes nothing. Any scroll
  /// (see the notification listener) hands the choice back to the scroll.
  void _touch(int i) {
    if (!mounted) return;
    final position = _controller.hasClients ? _controller.position : null;
    final scrolls =
        position != null &&
        position.hasContentDimensions &&
        position.maxScrollExtent > 0.5;
    if (scrolls && i != _activeSection(band: _bandExtent)) return;
    if (_held != i) setState(() => _held = i);
  }

  /// An indicator tap or Enter: pins section [k], then scrolls its heading to
  /// the frame's edge (clamped at the end, where [_held] keeps it shown).
  Future<void> _jumpTo(int k) async {
    setState(() => _held = k);
    final position = _controller.hasClients ? _controller.position : null;
    final headings = _readHeadings(bandHeight: _bandExtent);
    if (position == null ||
        headings == null ||
        !position.hasContentDimensions) {
      return;
    }
    final target = headings[k].clamp(0.0, position.maxScrollExtent);
    final motion = MotionPolicy.of(context);
    final id = ++_jump;
    _jumping = true;
    try {
      if (motion.reduceMotion) {
        position.jumpTo(target);
      } else {
        await position.animateTo(
          target,
          duration: motion.navigationForward,
          curve: Curves.easeInOutCubic,
        );
      }
    } finally {
      if (mounted && id == _jump) _jumping = false;
    }
  }

  /// Scroll-independent heading offsets, read from layout; null before the
  /// sections have laid out.
  List<double>? _readHeadings({required double bandHeight}) {
    final headings = <double>[];
    for (final key in _keys) {
      final box = key.currentContext?.findRenderObject();
      final sliver = box?.parent;
      if (sliver is! RenderSliver || sliver.geometry == null) return null;
      headings.add(sliver.constraints.precedingScrollExtent - bandHeight);
    }
    return headings;
  }

  @override
  Widget build(BuildContext context) {
    final sections = widget.sections;
    if (_keys.length != sections.length) {
      _keys = List<GlobalKey>.generate(sections.length, (_) => GlobalKey());
    }
    final adaptive = resolveAdaptiveContextFor(context);
    _dashes =
        adaptive.isPhoneFormFactor &&
        !adaptive.useDesktopShell &&
        sections.length <= kMaxSectionDashes;
    final column = SettingsPaneScope.maybeOf(context)?.previewColumn;
    if (column != null) {
      // The section list leads the options in Tab order, as the band does.
      return FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Options stop at the page measure; the preview follows them and
            // the slack stays on the end side.
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: kSettingsPageMeasure,
                ),
                child: FocusTraversalOrder(
                  order: const NumericFocusOrder(1),
                  child: _scrollView(banded: false),
                ),
              ),
            ),
            SizedBox(width: _previewGap(context)),
            FocusTraversalOrder(
              order: const NumericFocusOrder(0),
              child: Padding(
                padding: const EdgeInsets.only(top: kSectionPreviewColumnTop),
                // ponytail: scrolls only in a window too short for the frame and
                // the list; an indicator-less column would hide the sections.
                child: SingleChildScrollView(
                  primary: false,
                  child: SizedBox(
                    width: column,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          key: const ValueKey<String>('sectionPreviewFrame'),
                          height: kSettingsPreviewColumnHeight,
                          child: _buildFrame(context, column: true),
                        ),
                        const SizedBox(height: NavisSpace.md),
                        ListenableBuilder(
                          listenable: _controller,
                          builder: (context, _) => _SectionList(
                            labels: <String>[for (final s in sections) s.label],
                            active: _activeSection(band: 0),
                            rowHeight: adaptive.useDesktopShell ? 32 : 48,
                            onTap: _jumpTo,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => _scrollView(
        banded: constraints.maxHeight >= kSectionPreviewMinBodyHeight,
      ),
    );
  }

  Widget _scrollView({required bool banded}) {
    final sections = widget.sections;
    _bandExtent = banded
        ? kSectionPreviewBandHeight +
              (_dashes ? kSectionDashZone : _kTabStripHeight)
        : 0;
    return NotificationListener<ScrollMetricsNotification>(
      // A revealed option or a resize changes the range without a scroll.
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (n.depth == 0 && _held != null && !_jumping) {
            setState(() => _held = null);
          }
          return false;
        },
        child: DockInsetBuilder(
          builder: (context, dockInset) => SectionPreviewBand(
            inset: _bandExtent,
            child: CustomScrollView(
              key: _scrollKey,
              controller: _controller,
              scrollCacheExtent: widget.scrollCacheExtent,
              slivers: <Widget>[
                if (banded)
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _BandDelegate(
                      extent: _bandExtent,
                      builder: (context) => _buildFrame(context, column: false),
                    ),
                  ),
                for (var i = 0; i < sections.length; i++)
                  SliverToBoxAdapter(
                    // The key is on the outermost box: its parent is the sliver.
                    child: Listener(
                      key: _keys[i],
                      onPointerDown: (_) => _touch(i),
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        includeSemantics: false,
                        onFocusChange: (focused) {
                          if (focused) _touch(i);
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: sections[i].children,
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: dockInset)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The frame: a band across the top, or the column's rounded box.
  Widget _buildFrame(BuildContext context, {required bool column}) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: column
            ? Border.all(color: theme.dividerColor)
            : Border(bottom: BorderSide(color: theme.dividerColor)),
        borderRadius: column ? NavisRadius.mdAll : null,
      ),
      child: ClipRRect(
        borderRadius: column ? NavisRadius.mdAll : BorderRadius.zero,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => _band(context, column: column),
        ),
      ),
    );
  }

  Widget _band(BuildContext context, {required bool column}) {
    // A layout change that moves headings without a scroll (text scale, a
    // revealed option) is picked up by re-reading after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final fresh = _readHeadings(bandHeight: _bandExtent);
      if (fresh != null && !listEquals(fresh, _lastHeadings)) {
        _lastHeadings = fresh;
        setState(() {});
      }
    });
    final sections = widget.sections;
    final active = _activeSection(band: _bandExtent);
    final labels = <String>[for (final s in sections) s.label];
    final indicator = column
        ? null
        : _dashes
        ? _SectionDashes(labels: labels, active: active, onTap: _jumpTo)
        : _SectionTabs(labels: labels, active: active, onTap: _jumpTo);
    return _BandCell(
      label: sections[active].label,
      stage: sections[active].stage,
      counter: column || !_dashes
          ? null
          : AppLocalizations.of(context)!
                .appearancePreviewCounter(active + 1, sections.length),
      indicator: indicator,
      overlayIndicator: _dashes,
    );
  }
}

/// The height the pinned band covers at the top of the scroll view (0 in a
/// column or a plain list), so a row scrolled into view can clear it.
class SectionPreviewBand extends InheritedWidget {
  const new({required this.inset, required super.child, super.key});

  final double inset;

  static double insetOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SectionPreviewBand>()?.inset ?? 0;

  @override
  bool updateShouldNotify(SectionPreviewBand oldWidget) =>
      inset != oldWidget.inset;
}

class _BandDelegate extends SliverPersistentHeaderDelegate {
  const new({required this.extent, required this.builder});

  final double extent;
  final WidgetBuilder builder;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => builder(context);

  @override
  bool shouldRebuild(_BandDelegate oldDelegate) => true;
}

/// One frame's content: the "Preview · section" label (and the dashes'
/// counter) over the stage, then the indicator. A new stage type fades in; the
/// same type (Library to Artist) keeps the stage and only the label changes.
/// The tab strip sits under the stage; the dashes' hit boxes overlap its
/// bottom and fill [kSectionDashZone].
class _BandCell extends StatelessWidget {
  const new({
    required this.label,
    required this.stage,
    this.counter,
    this.indicator,
    this.overlayIndicator = false,
  });

  final String label;
  final Widget stage;
  final String? counter;
  final Widget? indicator;
  final bool overlayIndicator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final labelStyle = theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: theme.colorScheme.onSurfaceVariant,
    );
    // The label is the one semantic node: the stage is decorative.
    final cell = SizedBox(
      height: kSectionPreviewBandHeight,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppearanceLayout.gutterOf(context),
          vertical: NavisSpace.sm,
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      l10n.appearancePreviewLabel(label),
                      style: labelStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (counter != null)
                    ExcludeSemantics(
                      child: Text(
                        counter!,
                        style: labelStyle?.copyWith(
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: NavisSpace.xs),
              Expanded(
                child: ExcludeFocus(
                  child: AbsorbPointer(
                    child: ExcludeSemantics(
                      child: AnimatedSwitcher(
                        duration: MotionPolicy.of(context).tint,
                        layoutBuilder: (current, previous) => Stack(
                          fit: StackFit.expand,
                          children: <Widget>[...previous, ?current],
                        ),
                        child: KeyedSubtree(
                          key: ValueKey<Type>(stage.runtimeType),
                          child: stage,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (indicator == null) return cell;
    // The band's own surface sits under the ink, so the indicator brings a
    // transparent Material for its splashes and focus highlights.
    final inked = Material(type: MaterialType.transparency, child: indicator);
    if (!overlayIndicator) {
      return Column(children: <Widget>[cell, inked]);
    }
    return Stack(
      children: <Widget>[
        Column(
          children: <Widget>[
            cell,
            const SizedBox(height: kSectionDashZone),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: _kDashHitHeight,
          child: inked,
        ),
      ],
    );
  }
}

/// Hit height of a dash: its 20 dp zone plus 28 dp over the stage's bottom
/// (a pinned header hit-tests only inside its own extent, so not below it).
/// The ink is tighter: see [_DashInk].
const double _kDashHitHeight = kMinInteractiveDimension;

const double _kDashHeight = 4;

/// Gap under the dash, centring it in the [kSectionDashZone].
const double _kDashBottom = 8;

/// A dash's highlight, hover and splash: the dash inflated by 4 dp, a pill, so
/// a press never washes over the stage the 48 dp hit box overlaps.
class _DashInk extends InkResponse {
  const new({super.key, super.onTap, super.child})
    : super(
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        customBorder: const StadiumBorder(),
      );

  @override
  RectCallback? getRectCallback(RenderBox referenceBox) =>
      () => Rect.fromLTWH(
        0,
        referenceBox.size.height - _kDashBottom - _kDashHeight - NavisSpace.xxs,
        referenceBox.size.width,
        _kDashHeight + 2 * NavisSpace.xxs,
      );
}

Semantics _tabSemantics(
  BuildContext context, {
  required int index,
  required int count,
  required String label,
  required bool selected,
  required Widget child,
}) => Semantics(
  role: SemanticsRole.tab,
  selected: selected,
  button: true,
  label: label,
  hint: MaterialLocalizations.of(context)
      .tabLabel(tabIndex: index + 1, tabCount: count),
  child: child,
);

/// Phone indicator: one dash per section, the active one twice as wide.
class _SectionDashes extends StatelessWidget {
  const new({required this.labels, required this.active, required this.onTap});

  final List<String> labels;
  final int active;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Color colorOf(int i) => i == active
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: i < active ? 0.40 : 0.25);
    return Semantics(
      role: SemanticsRole.tabBar,
      explicitChildNodes: true,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppearanceLayout.gutterOf(context),
        ),
        child: Row(
          children: <Widget>[
            for (var i = 0; i < labels.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: NavisSpace.xxs),
              Expanded(
                flex: i == active ? 2 : 1,
                child: _tabSemantics(
                  context,
                  index: i,
                  count: labels.length,
                  label: labels[i],
                  selected: i == active,
                  child: _DashInk(
                    key: ValueKey<String>('sectionIndicator$i'),
                    onTap: () => onTap(i),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: _kDashBottom),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colorOf(i),
                            borderRadius: NavisRadius.xsAll,
                          ),
                          child: const SizedBox(
                            width: double.infinity,
                            height: _kDashHeight,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Indicator in the wider bands: a scrollable Material tab strip that follows
/// the active section.
class _SectionTabs extends StatefulWidget {
  const new({required this.labels, required this.active, required this.onTap});

  final List<String> labels;
  final int active;
  final ValueChanged<int> onTap;

  @override
  State<_SectionTabs> createState() => _SectionTabsState();
}

class _SectionTabsState extends State<_SectionTabs>
    with TickerProviderStateMixin {
  late TabController _tabs;
  // What [_tabs] was built for: its tap animation and length are final.
  Duration? _built;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rebuildTabs();
  }

  @override
  void didUpdateWidget(_SectionTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rebuildTabs();
    if (_tabs.index != widget.active) {
      _tabs.animateTo(widget.active, duration: MotionPolicy.of(context).tint);
    }
  }

  void _rebuildTabs() {
    final tint = MotionPolicy.of(context).tint;
    if (_built == tint && _tabs.length == widget.labels.length) return;
    final index = _built == null ? widget.active : _tabs.index;
    if (_built != null) _tabs.dispose();
    _built = tint;
    _tabs = TabController(
      length: widget.labels.length,
      initialIndex: index.clamp(0, widget.labels.length - 1),
      animationDuration: tint,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(fontWeight: FontWeight.w600);
    return SizedBox(
      height: _kTabStripHeight,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.5,
          child: TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsetsDirectional.only(start: NavisSpace.md),
            labelPadding: const EdgeInsets.symmetric(horizontal: 14),
            labelStyle: style,
            unselectedLabelStyle: style,
            labelColor: scheme.onSurface,
            unselectedLabelColor: scheme.onSurfaceVariant,
            indicatorColor: scheme.primary,
            indicatorSize: TabBarIndicatorSize.label,
            dividerHeight: 0,
            onTap: widget.onTap,
            tabs: <Widget>[
              for (var i = 0; i < widget.labels.length; i++)
                Tab(
                  key: ValueKey<String>('sectionIndicator$i'),
                  text: widget.labels[i],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Column indicator: the sections as a list under the frame.
class _SectionList extends StatelessWidget {
  const new({
    required this.labels,
    required this.active,
    required this.rowHeight,
    required this.onTap,
  });

  final List<String> labels;
  final int active;
  final double rowHeight;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(fontWeight: FontWeight.w600);
    return Semantics(
      role: SemanticsRole.tabBar,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (var i = 0; i < labels.length; i++)
            _tabSemantics(
              context,
              index: i,
              count: labels.length,
              label: labels[i],
              selected: i == active,
              child: InkWell(
                key: ValueKey<String>('sectionIndicator$i'),
                onTap: () => onTap(i),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: rowHeight),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(
                          width: 2,
                          color: i == active
                              ? scheme.primary
                              : Colors.transparent,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 12),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ExcludeSemantics(
                          child: Text(
                            labels[i],
                            style: style?.copyWith(
                              color: i == active
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
