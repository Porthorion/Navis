import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Height of the pinned preview frame.
const double kSectionPreviewBandHeight = 188;

/// Space above the preview column: where the first option's heading text
/// starts (its heading's top padding), so the frame lines up with the first
/// option row instead of the scroll view's top.
const double kSectionPreviewColumnTop = NavisSpace.md;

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

/// A scroll view with one preview frame pinned above its sections. The frame
/// shows the stage of the section [sectionPreviewAt] picks and fades to the
/// next one when it changes.
///
/// In two-pane Settings with room ([SettingsPaneScope.previewColumn]) the frame
/// is a column beside the scroll view instead, at its natural height
/// ([kSettingsPreviewColumnHeight]), and the scroll view has no band to
/// reserve.
class SectionPreviewScrollView extends StatefulWidget {
  const new({required this.sections, super.key});

  final List<PreviewSection> sections;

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
  // The section a touch pinned until the next scroll (see _touch).
  int? _held;
  // Where the list starts under the frame: the band's height, 0 in a column.
  double _bandExtent = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _activeSection({required double band}) {
    final position = _controller.hasClients ? _controller.position : null;
    final measured = position != null && position.hasContentDimensions;
    return sectionPreviewAt(
      headings:
          _readHeadings(bandHeight: band) ??
          List<double>.filled(widget.sections.length, 0),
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
    final column = SettingsPaneScope.maybeOf(context)?.previewColumn;
    if (column != null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(child: _scrollView(banded: false)),
          const SizedBox(width: kSettingsPaneGap),
          Padding(
            padding: const EdgeInsets.only(top: kSectionPreviewColumnTop),
            child: SizedBox(
              key: const ValueKey<String>('sectionPreviewFrame'),
              width: column,
              height: kSettingsPreviewColumnHeight,
              child: _buildFrame(context, column: true),
            ),
          ),
        ],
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
    _bandExtent = banded ? kSectionPreviewBandHeight : 0;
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
          if (n.depth == 0 && _held != null) setState(() => _held = null);
          return false;
        },
        child: CustomScrollView(
          key: _scrollKey,
          controller: _controller,
          slivers: <Widget>[
            if (banded)
              SliverPersistentHeader(
                pinned: true,
                delegate: _BandDelegate(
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
          ],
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
    // The column has no band over the list, so headings start at 0.
    final bandHeight = column ? 0.0 : kSectionPreviewBandHeight;
    // A layout change that moves headings without a scroll (text scale, a
    // revealed option) is picked up by re-reading after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final fresh = _readHeadings(bandHeight: bandHeight);
      if (fresh != null && !listEquals(fresh, _lastHeadings)) {
        _lastHeadings = fresh;
        setState(() {});
      }
    });
    final current = widget.sections[_activeSection(band: bandHeight)];
    return _BandCell(label: current.label, stage: current.stage);
  }
}

class _BandDelegate extends SliverPersistentHeaderDelegate {
  const new({required this.builder});

  final WidgetBuilder builder;

  @override
  double get minExtent => kSectionPreviewBandHeight;

  @override
  double get maxExtent => kSectionPreviewBandHeight;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => builder(context);

  @override
  bool shouldRebuild(_BandDelegate oldDelegate) => true;
}

/// One frame's content: the "Preview · section" label over the stage. A new
/// stage type fades in; the same type (Library to Artist) keeps the stage and
/// only the label changes.
class _BandCell extends StatelessWidget {
  const new({required this.label, required this.stage});

  final String label;
  final Widget stage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    // The label is the one semantic node: the stage is decorative.
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppearanceLayout.gutterOf(context),
        vertical: NavisSpace.sm,
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              l10n.appearancePreviewLabel(label),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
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
    );
  }
}
