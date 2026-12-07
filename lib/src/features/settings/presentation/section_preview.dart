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

/// Below this body height (three frames) the page is a plain list: a frame
/// would take too much of a landscape phone or a small desktop window.
const double kSectionPreviewMinBodyHeight = 3 * kSectionPreviewBandHeight;

/// Where the pinned frame is for a scroll position: section `index`, and how
/// far the push to the next section has run (`progress`, 0 to 1).
///
/// `headings` holds each section's heading-row top, measured from the list
/// start under the frame. The push runs over exactly `row` pixels of
/// scrolling, from the next heading being `row` below the frame's bottom edge
/// to it touching that edge. Same-surface neighbours (`labelOnly`) only
/// change the label. With `reduced` there is no push: the swap happens when
/// the heading reaches the edge.
({int index, double progress, bool labelOnly}) sectionPreviewAt({
  required List<double> headings,
  required List<Object> surfaces,
  required double scroll,
  required bool reduced,
  double row = 56,
}) {
  var index = 0;
  for (var i = 1; i < headings.length; i++) {
    if (headings[i] - scroll <= 0) index = i;
  }
  final hasNext = index + 1 < headings.length;
  final progress = !hasNext || reduced
      ? 0.0
      : ((row - (headings[index + 1] - scroll)) / row).clamp(0.0, 1.0);
  return (
    index: index,
    progress: progress,
    labelOnly: hasNext && surfaces[index] == surfaces[index + 1],
  );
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

/// A scroll view with one preview frame pinned above its sections. Scrolling
/// pushes the next section's stage up into the frame, one row at a time.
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

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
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
          Expanded(child: _scrollView(banded: false, tail: true)),
          const SizedBox(width: kSettingsPaneGap),
          Padding(
            padding: const EdgeInsets.only(top: kSectionPreviewColumnTop),
            child: SizedBox(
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

  /// With [tail] the list ends in blank room for the last heading to reach
  /// the frame's edge (the band's bottom, or the list top for a column), so
  /// the last stage can be shown. A plain list has none.
  Widget _scrollView({required bool banded, bool? tail}) {
    final sections = widget.sections;
    return CustomScrollView(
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
            child: Column(
              key: _keys[i],
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: sections[i].children,
            ),
          ),
        if (tail ?? banded)
          SliverLayoutBuilder(
            builder: (context, c) {
              final box = _keys.last.currentContext?.findRenderObject();
              final last = box is RenderBox && box.hasSize
                  ? box.size.height
                  : 0.0;
              final room =
                  c.viewportMainAxisExtent -
                  (banded ? kSectionPreviewBandHeight : 0) -
                  last;
              return SliverToBoxAdapter(
                child: SizedBox(height: room < 0 ? 0 : room),
              );
            },
          ),
      ],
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
    final sections = widget.sections;
    // The column has no band over the list, so headings start at 0.
    final bandHeight = column ? 0.0 : kSectionPreviewBandHeight;
    final headings =
        _readHeadings(bandHeight: bandHeight) ??
        List<double>.filled(sections.length, 0);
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
    final at = sectionPreviewAt(
      headings: headings,
      surfaces: <Object>[for (final s in sections) s.stage.runtimeType],
      scroll: _controller.hasClients ? _controller.offset : 0,
      reduced: MotionPolicy.of(context).reduceMotion,
    );
    final current = sections[at.index];
    final next = at.index + 1 < sections.length ? sections[at.index + 1] : null;
    final p = at.progress;
    final h = column ? kSettingsPreviewColumnHeight : kSectionPreviewBandHeight;
    Widget cell(PreviewSection s) => _BandCell(label: s.label, stage: s.stage);
    // One Stack at every position keeps the current stage mounted.
    final slide = next != null && p > 0 && !at.labelOnly;
    return Stack(
      children: <Widget>[
        Positioned(
          left: 0,
          right: 0,
          top: slide ? -p * h : 0,
          height: h,
          child: next != null && p > 0 && at.labelOnly
              ? _BandCell(
                  label: current.label,
                  nextLabel: next.label,
                  labelMix: p,
                  stage: current.stage,
                )
              : cell(current),
        ),
        if (slide)
          Positioned(
            left: 0,
            right: 0,
            top: (1 - p) * h,
            height: h,
            child: cell(next),
          ),
      ],
    );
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

/// One frame's content: the "Preview · section" label over the stage. With
/// [nextLabel] the two labels crossfade by [labelMix] and the stage stays.
class _BandCell extends StatelessWidget {
  const new({
    required this.label,
    required this.stage,
    this.nextLabel,
    this.labelMix = 0,
  });

  final String label;
  final String? nextLabel;
  final double labelMix;
  final Widget stage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final style = theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget text(String s, double opacity) => Opacity(
      opacity: opacity,
      child: Text(l10n.appearancePreviewLabel(s), style: style),
    );
    // The label is the one semantic node: the stage is decorative.
    final shown = labelMix >= 0.5 ? nextLabel! : label;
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
            if (nextLabel == null)
              text(label, 1)
            else
              Stack(
                children: <Widget>[
                  ExcludeSemantics(child: text(label, 1 - labelMix)),
                  ExcludeSemantics(child: text(nextLabel!, labelMix)),
                  Semantics(
                    label: l10n.appearancePreviewLabel(shown),
                    child: const SizedBox.shrink(),
                  ),
                ],
              ),
            const SizedBox(height: NavisSpace.xs),
            Expanded(
              child: ExcludeFocus(
                child: AbsorbPointer(child: ExcludeSemantics(child: stage)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
