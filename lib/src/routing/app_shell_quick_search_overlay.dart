part of 'app_shell.dart';

/// The desktop quick search (Ctrl/Cmd+F): a 640 wide card over a scrim, with
/// a live preview of the local library under the filter chips.
class _DesktopQuickSearchOverlay extends ConsumerStatefulWidget {
  const new({
    required this.controller,
    required this.focusNode,
    required this.onDismiss,
    required this.onOpen,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// Esc or a click outside: closes and hands focus back.
  final VoidCallback onDismiss;

  /// A preview row was chosen. The shell opens it with its own context, which
  /// outlives this overlay, and closes the overlay without returning focus.
  final void Function(Object hit) onOpen;
  final void Function(
    String, {
    SearchResultType? filter,
    required bool explicitFilter,
  })
  onSubmitted;

  @override
  ConsumerState<_DesktopQuickSearchOverlay> createState() =>
      _DesktopQuickSearchOverlayState();
}

class _DesktopQuickSearchOverlayState
    extends ConsumerState<_DesktopQuickSearchOverlay> {
  static const List<SearchResultType?> _filterValues = [
    null,
    ...SearchResultType.values,
  ];

  int _selectedIndex = 0;
  bool _explicitFilter = false;
  final _selectedChipKey = GlobalKey();

  // The preview row Enter opens once the arrows moved to it; before that
  // Enter submits to the Search tab.
  int _highlight = 0;
  bool _arrowed = false;
  String _query = '';
  // Hits of the last finished query, kept while the next one loads so typing
  // never blanks the card.
  List<Object> _lastHits = const <Object>[];

  @override
  void initState() {
    super.initState();
    _query = widget.controller.text;
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final text = widget.controller.text;
    if (text == _query) return;
    setState(() {
      _query = text;
      _highlight = 0;
      _arrowed = false;
    });
  }

  /// New rows start over: no arrowed highlight carries onto a different list.
  void _resetArrows(List<Object> next) {
    if (identical(next, _lastHits)) return;
    _highlight = 0;
    _arrowed = false;
  }

  bool get _composing => widget.controller.value.composing.isValid;

  /// Scrolls the selected chip into view; focus stays in the text field, so
  /// the chip row would not follow keyboard selection on its own.
  void _revealSelectedChip() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _selectedChipKey.currentContext;
      if (mounted && context != null) {
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 150),
        );
      }
    });
  }

  void _selectChip(int index) {
    setState(() {
      _selectedIndex = index;
      _explicitFilter = true;
      _highlight = 0;
      _arrowed = false;
    });
    _revealSelectedChip();
  }

  void _cycleNext() => _selectChip((_selectedIndex + 1) % _filterValues.length);

  void _cyclePrev() => _selectChip(
    (_selectedIndex - 1 + _filterValues.length) % _filterValues.length,
  );

  void _submit() {
    widget.onSubmitted(
      widget.controller.text,
      filter: _filterValues[_selectedIndex],
      explicitFilter: _explicitFilter,
    );
  }

  void _open(Object hit) => widget.onOpen(hit);

  /// Enter in the field: opens the row the arrows moved to, else submits.
  void _onFieldSubmitted(List<Object> hits) {
    if (_arrowed && _highlight < hits.length) {
      _open(hits[_highlight]);
    } else {
      _submit();
    }
  }

  KeyEventResult _onKey(KeyEvent event, List<Object> hits, bool loading) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // While an IME composes, its candidate list owns the arrows and keys.
    if (_composing) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (event is KeyDownEvent && key == LogicalKeyboardKey.tab) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        _cyclePrev();
      } else {
        _cycleNext();
      }
      return KeyEventResult.handled;
    }
    if (hits.isNotEmpty &&
        (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowUp)) {
      // Rows still on screen belong to the previous query: Enter must never
      // open one the user did not see for this one.
      if (loading) return KeyEventResult.handled;
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      setState(() {
        _highlight = (_highlight + step + hits.length) % hits.length;
        _arrowed = true;
      });
      return KeyEventResult.handled;
    }
    // Arrows move the caret while there is text; only an empty field uses
    // them to change the filter.
    if (event is KeyDownEvent && widget.controller.text.isEmpty) {
      if (key == LogicalKeyboardKey.arrowRight) {
        _cycleNext();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        _cyclePrev();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Widget _hint(BuildContext context, String key, String action) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: colors.onSurfaceVariant);
    return Semantics(
      container: true,
      label: l10n.quickSearchFooterHintSemantics(key, action),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: colors.outlineVariant),
                borderRadius: NavisShapeData.of(context).xsAll,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                child: Text(key, style: small),
              ),
            ),
            Text(action, style: small),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final motion = MotionPolicy.of(context);
    final filterLabels = <String>[
      for (final type in _filterValues)
        switch (type) {
          null => l10n.quickSearchEverything,
          SearchResultType.artists => l10n.searchArtistsSection,
          SearchResultType.albums => l10n.searchAlbumsSection,
          SearchResultType.songs => l10n.searchSongsSection,
          SearchResultType.playlists => l10n.searchPlaylistsSection,
          SearchResultType.radio => l10n.searchRadioSection,
        },
    ];
    final query = _query.trim();
    final preview = query.isEmpty
        ? const AsyncData<List<Object>>(<Object>[])
        : ref.watch(
            quickSearchPreviewProvider((
              query: query,
              filter: _filterValues[_selectedIndex],
            )),
          );
    final loading = preview.isLoading;
    if (query.isEmpty) {
      _lastHits = const <Object>[];
    } else if (preview.hasValue) {
      _resetArrows(preview.requireValue);
      _lastHits = preview.requireValue;
    } else if (preview.hasError) {
      _resetArrows(const <Object>[]);
      _lastHits = const <Object>[];
    }
    final hits = _lastHits;
    final noResults = query.isNotEmpty && !loading && hits.isEmpty;
    final footerAction = _arrowed && hits.isNotEmpty
        ? l10n.quickSearchFooterOpen
        : hits.isNotEmpty
        ? l10n.quickSearchFooterShowAll
        : l10n.quickSearchFooterSearch;
    final hasText = query.isNotEmpty;
    return FocusScope(
      autofocus: true,
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (intent) {
                // Esc belongs to the IME while it composes.
                if (!_composing) widget.onDismiss();
                return null;
              },
            ),
          },
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: motion.surface,
            curve: Curves.easeOutCubic,
            builder: (context, value, child) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onDismiss,
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.44 * value),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 120, 16, 16),
                      child: Opacity(
                        opacity: value,
                        child: Transform.translate(
                          offset: Offset(0, 12 * (1 - value)),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: GestureDetector(
                onTap: () {},
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: true,
                  explicitChildNodes: true,
                  label: l10n.desktopShortcutsQuickSearchTitle,
                  child: Material(
                    key: const ValueKey('quickSearchCard'),
                    elevation: 12,
                    color: colorScheme.surfaceContainerHigh,
                    borderRadius: NavisShapeData.of(context).xlAll,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              const Icon(Icons.search),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Focus(
                                  onKeyEvent: (node, event) =>
                                      _onKey(event, hits, loading),
                                  child: TextField(
                                    key: const ValueKey(
                                      'desktopQuickSearchField',
                                    ),
                                    controller: widget.controller,
                                    focusNode: widget.focusNode,
                                    autofocus: true,
                                    textInputAction: TextInputAction.search,
                                    decoration: InputDecoration(
                                      hintText: l10n.quickSearchHint,
                                      border: InputBorder.none,
                                      filled: false,
                                      isDense: true,
                                    ),
                                    onSubmitted: (_) => _onFieldSubmitted(hits),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: l10n.quickSearchSubmitTooltip,
                                onPressed: _submit,
                                color: hasText
                                    ? null
                                    : colorScheme.onSurface.withValues(
                                        alpha: 0.38,
                                      ),
                                style: hasText
                                    ? IconButton.styleFrom(
                                        backgroundColor: colorScheme.primary,
                                        foregroundColor: colorScheme.onPrimary,
                                      )
                                    : null,
                                icon: const Icon(Icons.arrow_forward_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: 8,
                              children: <Widget>[
                                for (int i = 0; i < filterLabels.length; i++)
                                  FilterChip(
                                    key: _selectedIndex == i
                                        ? _selectedChipKey
                                        : null,
                                    label: Text(filterLabels[i]),
                                    selected: _selectedIndex == i,
                                    onSelected: (_) => _selectChip(i),
                                    visualDensity: VisualDensity.compact,
                                    showCheckmark: false,
                                  ),
                              ],
                            ),
                          ),
                          if (hits.isNotEmpty)
                            Flexible(
                              child: QuickSearchPreviewList(
                                hits: hits,
                                selected: _highlight,
                                onOpen: _open,
                              ),
                            )
                          else if (noResults)
                            QuickSearchNoResults(query: query),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              _hint(
                                context,
                                l10n.quickSearchKeyEnter,
                                footerAction,
                              ),
                              _hint(
                                context,
                                l10n.quickSearchKeyEsc,
                                l10n.quickSearchFooterClose,
                              ),
                            ],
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
  }
}
