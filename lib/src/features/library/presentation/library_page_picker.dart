part of 'library_screen.dart';

/// Touch Library header: the current page's name as a picker button, and one
/// dash per visible page below it. Replaces the section [TabBar] on phone and
/// tablet; the pager under it is the same [TabBarView].
class _LibraryPageHeader extends StatefulWidget {
  const new({
    required this.controller,
    required this.sections,
    required this.tablet,
    required this.onSelect,
    required this.onEditPages,
  });

  final TabController controller;
  final List<LibrarySection> sections;
  final bool tablet;

  /// Switches the pager. The screen reads its current [TabController] when
  /// this runs: the controller is replaced when the page set changes.
  final ValueChanged<LibrarySection> onSelect;
  final VoidCallback onEditPages;

  @override
  State<_LibraryPageHeader> createState() => _LibraryPageHeaderState();
}

/// Where the pager is: `fraction` of the way from page `from` to page `to`.
typedef _PageProgress = ({int from, int to, double fraction});

class _LibraryPageHeaderState extends State<_LibraryPageHeader> {
  static const double _rowHeight = 52;
  final MenuController _menu = MenuController();
  bool _open = false;

  /// A picker tap sets the controller's index at once and sweeps its value
  /// through every page between, so the header follows previous to new index
  /// only. A drag leaves the index alone and moves the value between two
  /// neighbours.
  _PageProgress _progress() {
    final c = widget.controller;
    final value = c.animation!.value;
    if (c.indexIsChanging) {
      final from = c.previousIndex;
      final to = c.index;
      if (from == to) return (from: to, to: to, fraction: 0);
      final f = ((value - from) / (to - from)).clamp(0.0, 1.0);
      return (from: from, to: to, fraction: f);
    }
    final last = c.length - 1;
    final from = value.floor().clamp(0, last);
    final to = math.min(from + 1, last);
    return (from: from, to: to, fraction: to == from ? 0 : value - from);
  }

  Future<void> _openSheet() async {
    setState(() => _open = true);
    await showNavisModalSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => _LibraryPagePickerList(
        popover: false,
        onSelect: (section) {
          Navigator.pop(sheetContext);
          widget.onSelect(section);
        },
        onEditPages: () {
          Navigator.pop(sheetContext);
          widget.onEditPages();
        },
      ),
    );
    if (mounted) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final controller = widget.controller;
    final rtl = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    final tablet = widget.tablet;
    final gutter = tablet ? 16.0 : 12.0;

    Widget button(Widget titles, String page) {
      final VoidCallback onTap = tablet
          ? () => _menu.isOpen ? _menu.close() : _menu.open()
          : _openSheet;
      final content = Semantics(
        button: true,
        label: l10n.libraryPagePickerLabel(page),
        // excludeSemantics drops the InkWell's action: give it back here.
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey<String>('libraryPagePickerButton'),
          borderRadius: BorderRadius.circular(NavisRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(child: titles),
                  Icon(
                    _open
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 24,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (!tablet) return content;
      // The menu panel scrolls on its own; without this it would share the
      // page route's primary controller with the lists under the header.
      return PrimaryScrollController.none(
        child: MenuAnchor(
          controller: _menu,
          onOpen: () => setState(() => _open = true),
          onClose: () => setState(() => _open = false),
          alignmentOffset: const Offset(0, 4),
          style: MenuStyle(
            minimumSize: const WidgetStatePropertyAll<Size>(
              Size.fromWidth(300),
            ),
            backgroundColor: WidgetStatePropertyAll<Color>(
              colors.surfaceContainer,
            ),
            shape: WidgetStatePropertyAll<OutlinedBorder>(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(NavisRadius.xl),
              ),
            ),
          ),
          menuChildren: <Widget>[
            _LibraryPagePickerList(
              popover: true,
              onSelect: (section) {
                _menu.close();
                widget.onSelect(section);
              },
              onEditPages: () {
                _menu.close();
                widget.onEditPages();
              },
            ),
          ],
          child: content,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        Widget title(int index, {double opacity = 1, double dx = 0}) {
          Widget text = Text(
            librarySectionLabel(l10n, widget.sections[index]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineMedium,
          );
          if (dx != 0 || opacity != 1) {
            text = Opacity(
              opacity: opacity,
              child: Transform.translate(offset: Offset(dx, 0), child: text),
            );
          }
          return text;
        }

        // A title's one-line size at the current text scale, its width capped
        // to what the row leaves beside the chevron (button padding 8 + 8 and
        // the 24 px icon).
        final maxTitle = math.max(
          0.0,
          width - 48 - OfflineGlyph.reserve - 16 - 24,
        );
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        Size titleBox(int index) {
          final painter = TextPainter(
            text: TextSpan(
              text: librarySectionLabel(l10n, widget.sections[index]),
              style: theme.textTheme.headlineMedium,
            ),
            maxLines: 1,
            textDirection: direction,
            textScaler: scaler,
          )..layout();
          final size = Size(
            math.min(painter.width.ceilToDouble(), maxTitle),
            painter.height,
          );
          painter.dispose();
          return size;
        }

        Widget swipeTitles(_PageProgress p, double f, double dir, double w) {
          final from = titleBox(p.from);
          final to = titleBox(p.to);
          return ClipRect(
            child: SizedBox(
              width: from.width + (to.width - from.width) * f,
              height: math.max(from.height, to.height),
              child: Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  PositionedDirectional(
                    start: 0,
                    top: 0,
                    bottom: 0,
                    width: from.width,
                    child: title(p.from, opacity: 1 - f, dx: -dir * f * w / 2),
                  ),
                  PositionedDirectional(
                    start: 0,
                    top: 0,
                    bottom: 0,
                    width: to.width,
                    child: title(p.to, opacity: f, dx: dir * (1 - f) * w / 2),
                  ),
                ],
              ),
            ),
          );
        }

        return AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            controller,
            controller.animation!,
          ]),
          builder: (context, _) {
            final p = _progress();
            final f = p.fraction;
            final resting = f < 0.001 || f > 0.999;
            final shown = f > 0.999 ? p.to : p.from;
            final page = widget.sections[controller.index];
            final dir = (p.to - p.from).sign.toDouble() * rtl;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ClipRect(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: _rowHeight),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Padding(
                              padding: EdgeInsetsDirectional.only(
                                start: gutter,
                              ),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: math.max(
                                    0,
                                    width - 48 - OfflineGlyph.reserve,
                                  ),
                                ),
                                child: button(
                                  resting
                                      ? title(shown)
                                      // The title slot grows from the outgoing
                                      // to the incoming title's width, so the
                                      // chevron travels with the visible title.
                                      : swipeTitles(p, f, dir, width),
                                  librarySectionLabel(l10n, page),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const OfflineGlyph(),
                        const LibrarySyncRing(),
                      ],
                    ),
                  ),
                ),
                if (widget.sections.length > 1)
                  _LibraryPageDashes(
                    count: widget.sections.length,
                    progress: p,
                    tablet: tablet,
                  ),
                const SizedBox(height: 4),
              ],
            );
          },
        );
      },
    );
  }
}

/// One dash per page and an accent pill that slides, and stretches, between
/// them as the pager moves. Decoration: not announced, not tappable.
class _LibraryPageDashes extends StatelessWidget {
  const new({
    required this.count,
    required this.progress,
    required this.tablet,
  });

  final int count;
  final _PageProgress progress;
  final bool tablet;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dash = tablet ? 8.0 : 12.0;
    final pill = tablet ? 20.0 : 24.0;
    final pitch = tablet ? 12.0 : 30.0;
    final f = progress.fraction;
    final center =
        ((progress.from + (progress.to - progress.from) * f) + 0.5) * pitch;
    final pillWidth = pill + 24 * math.min(f, 1 - f);
    final inactive = tablet
        ? colors.outlineVariant
        : colors.onSurfaceVariant.withValues(alpha: 0.6);
    Widget bar(Color color, [Key? key]) => DecoratedBox(
      key: key,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(NavisRadius.pill),
      ),
    );
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          top: 4,
          start: tablet ? 0 : 20 - (pitch - pill) / 2,
        ),
        // Phone: the first pill starts under the title text (header gutter 12
        // + button padding 8); tablet keeps the strip centred.
        child: Align(
          alignment: tablet
              ? Alignment.center
              : AlignmentDirectional.centerStart,
          child: SizedBox(
            key: const ValueKey<String>('libraryPageDashes'),
            width: count * pitch,
            height: 4,
            child: Stack(
              children: <Widget>[
                for (var i = 0; i < count; i++)
                  PositionedDirectional(
                    start: i * pitch + (pitch - dash) / 2,
                    width: dash,
                    top: 0,
                    bottom: 0,
                    child: bar(
                      inactive,
                      ValueKey<String>('libraryPageDash-$i'),
                    ),
                  ),
                PositionedDirectional(
                  start: center - pillWidth / 2,
                  width: pillWidth,
                  top: 0,
                  bottom: 0,
                  child: bar(
                    colors.primary,
                    const ValueKey<String>('libraryPageDashActive'),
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

/// The page list shared by the phone sheet and the tablet popover. Watches the
/// visible pages itself, so a visibility change while it is open rebuilds it.
class _LibraryPagePickerList extends ConsumerWidget {
  const new({
    required this.popover,
    required this.onSelect,
    required this.onEditPages,
  });

  final bool popover;
  final ValueChanged<LibrarySection> onSelect;
  final VoidCallback onEditPages;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sections = ref.watch(visibleLibrarySectionsProvider);
    final current = ref.watch(librarySectionProvider);
    final rowHeight = popover ? 52.0 : 56.0;

    Widget row({
      required Key key,
      required String label,
      required VoidCallback onTap,
      IconData? icon,
      IconData? trailingIcon,
      int? count,
      bool selected = false,
      bool accent = false,
    }) {
      final nameStyle = textTheme.bodyLarge?.copyWith(
        color: selected || accent ? colors.primary : colors.onSurface,
        fontWeight: selected || accent ? FontWeight.w600 : null,
      );
      final countText = count == null
          ? null
          : Text(
              '$count',
              style: textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            );
      final trailing = <Widget>[
        ?countText,
        if (selected) ...<Widget>[
          if (countText != null) const SizedBox(width: 12),
          Icon(Icons.check, size: 20, color: colors.primary),
        ],
        if (trailingIcon != null)
          Icon(trailingIcon, size: 24, color: colors.onSurfaceVariant),
      ];
      if (popover) {
        // Merged, so the focusable item node itself carries the state.
        return MergeSemantics(
          child: Semantics(
            selected: selected,
            child: MenuItemButton(
              key: key,
              onPressed: onTap,
              style: ButtonStyle(
                minimumSize: WidgetStatePropertyAll<Size>(Size(300, rowHeight)),
                backgroundColor: WidgetStatePropertyAll<Color?>(
                  selected ? colors.surfaceContainerHigh : null,
                ),
              ),
              trailingIcon: trailing.isEmpty
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: trailing),
              child: Text(label, style: nameStyle),
            ),
          ),
        );
      }
      return Semantics(
        selected: selected,
        child: Material(
          color: selected ? colors.surfaceContainerHigh : Colors.transparent,
          child: InkWell(
            key: key,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: rowHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: <Widget>[
                    if (icon != null) ...<Widget>[
                      Icon(
                        icon,
                        size: 24,
                        color: selected
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 16),
                    ],
                    Expanded(child: Text(label, style: nameStyle)),
                    ...trailing,
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final rows = <Widget>[
      for (final section in sections)
        row(
          key: ValueKey<String>('libraryPagePickerRow-${section.name}'),
          label: librarySectionLabel(l10n, section),
          icon: librarySectionIcon(section),
          count: ref.watch(librarySectionCountProvider(section)),
          selected: section == current,
          onTap: () => onSelect(section),
        ),
      SizedBox(height: popover ? 4 : 8),
      row(
        key: const ValueKey<String>('libraryPagePickerEditPages'),
        label: l10n.libraryEditPages,
        icon: Icons.tune_rounded,
        trailingIcon: popover ? null : Icons.chevron_right_rounded,
        accent: popover,
        onTap: onEditPages,
      ),
    ];
    final list = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
    if (popover) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: list,
      );
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: list,
      ),
    );
  }
}
