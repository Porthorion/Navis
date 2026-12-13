part of 'app_shell.dart';

class _QueueOverlay extends StatefulWidget {
  const new({super.key, required this.onDismiss, this.floatingWindow = false});

  final VoidCallback onDismiss;
  final bool floatingWindow;

  @override
  State<_QueueOverlay> createState() => _QueueOverlayState();
}

class _QueueOverlayState extends State<_QueueOverlay>
    with SingleTickerProviderStateMixin {
  static const double _sheetHeightFactor = 0.95;
  static const Duration _openDuration = Duration(milliseconds: 230);

  late final AnimationController _controller;

  // Scroll controller shared with the queue list so we know when the list
  // is at the top and a downward drag should move the sheet instead.
  final ScrollController _scrollController = ScrollController();

  late final QueueSheetDragTracker _drag;
  bool _dismissing = false;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _openDuration);
    _drag = QueueSheetDragTracker(
      isListAtTop: _listAtTopAt,
      isDismissing: () => _dismissing,
      onDragDelta: (dy) => _controller.value =
          (_controller.value - dy / _sheetHeight).clamp(0.0, 1.0),
      onDragEnd: _onDragEnd,
      onDragCancel: _onDragCancel,
      onPull: _onPull,
      onSettle: () {
        if (_controller.value < 0.999) _settleOpen();
      },
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void didUpdateWidget(covariant _QueueOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A layout switch (rotation or pane resize) rebuilds the queue list, so a
    // reorder or swipe in flight never reports its end; clear the gesture
    // flags or drag-to-dismiss stays disabled.
    if (oldWidget.floatingWindow != widget.floatingWindow) {
      if (_drag.resetForLayoutSwitch() && !_dismissing) {
        _controller.animateTo(1, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = MotionPolicy.of(context).surface;
    _controller.duration = duration;
    if (!_opened) {
      _opened = true;
      if (duration == Duration.zero) {
        _controller.value = 1;
      } else {
        _controller.animateTo(1, curve: Curves.easeOutCubic);
      }
    } else if (duration == Duration.zero && !_dismissing) {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _drag.dispose();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  double get _sheetHeight =>
      MediaQuery.of(context).size.height * _sheetHeightFactor;

  void _dismiss({double velocity = 0}) {
    if (_dismissing) return;
    NavisHaptics.dragEnd(HapticCategory.playerGestures);
    _drag.resetPull();
    _dismissing = true;
    if (MotionPolicy.of(context).reduceMotion) {
      _controller.value = 0;
      widget.onDismiss();
      return;
    }
    unawaited(
      _controller
          .fling(
            velocity: -math.max(
              QueueSheetDragTracker.minSettleVelocity,
              velocity / _sheetHeight,
            ),
          )
          .whenComplete(widget.onDismiss),
    );
  }

  void dismissAnimated() => _dismiss();

  bool get isDismissing => _dismissing;

  void _onPull(double dragDistance) {
    _controller.value = (_controller.value - dragDistance / _sheetHeight).clamp(
      0.0,
      1.0,
    );
    if (_drag.pullDistance >= QueueSheetDragTracker.pullDismissDistance ||
        _controller.value < 0.72) {
      _dismiss();
    }
  }

  /// Whether a downward drag at [globalPosition] should move the sheet: the
  /// list is at its top, or the pointer is outside the list (header and drag
  /// handle), since the queue opens scrolled to the playing song.
  bool _listAtTopAt(Offset globalPosition) {
    if (!_scrollController.hasClients) return true;
    final position = _scrollController.position;
    if (position.pixels <= 0.0) return true;
    final box = position.context.storageContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return true;
    return !(Offset.zero & box.size).contains(
      box.globalToLocal(globalPosition),
    );
  }

  void _onDragEnd(double velocity) {
    // A fast upward flick re-opens, however far the sheet was pulled down.
    final flickedUp = velocity < -QueueSheetDragTracker.flingVelocityThreshold;
    if (!flickedUp &&
        (velocity > QueueSheetDragTracker.flingVelocityThreshold ||
            _controller.value < 0.7)) {
      _dismiss(velocity: velocity);
    } else {
      _settleOpen();
    }
  }

  void _onDragCancel(bool wasDragging) {
    // If the sheet was being dragged and is already partially down, dismiss.
    if (wasDragging && _controller.value < 0.85) {
      _dismiss();
    } else if (_controller.value < 0.99) {
      _settleOpen();
    }
  }

  void _settleOpen() {
    if (MotionPolicy.of(context).reduceMotion) {
      _controller.value = 1;
      return;
    }
    _controller.fling(velocity: QueueSheetDragTracker.minSettleVelocity);
  }

  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final progress = _controller.value;
        final scrimOpacity = progress * 0.45;
        final useFloatingWindow = widget.floatingWindow;
        final heightFactor = useFloatingWindow ? 0.72 : _sheetHeightFactor;

        final queueContent = QueueSheet(
          scrollController: _scrollController,
          sheetDragActive: _drag.draggingSheet,
          onReorderDragChanged: _drag.setReorderActive,
          onItemSwipeActiveChanged: _drag.setItemSwiping,
          onClose: _dismiss,
          embeddedMode: useFloatingWindow,
        );

        final queueSurface = useFloatingWindow
            ? Material(
                color: Theme.of(context).colorScheme.surface,
                elevation: 14,
                borderRadius: NavisShapeData.of(context).xlAll,
                clipBehavior: Clip.antiAlias,
                child: queueContent,
              )
            : queueContent;

        return FocusScope(
          autofocus: true,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: progress < 0.01,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismiss,
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: scrimOpacity),
                    ),
                  ),
                ),
              ),
              // Sheet — slides up from the bottom with 1:1 finger tracking.
              if (useFloatingWindow)
                Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    // N0: window-level on the rail layout, so clear the system
                    // insets (zero on desktop, where this is unchanged).
                    padding:
                        const EdgeInsets.all(12) +
                        MediaQuery.viewPaddingOf(context),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: 320,
                        maxWidth: math.min(
                          560,
                          MediaQuery.sizeOf(context).width * 0.46,
                        ),
                      ),
                      child: FractionallySizedBox(
                        heightFactor: heightFactor,
                        widthFactor: 1,
                        child: FractionalTranslation(
                          key: const ValueKey<String>(
                            'queueOverlayTranslation',
                          ),
                          translation: Offset(0, 1 - progress),
                          child: IgnorePointer(
                            ignoring: _dismissing,
                            child: _drag.listener(child: queueSurface),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else
                Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: heightFactor,
                    widthFactor: 1,
                    child: FractionalTranslation(
                      key: const ValueKey<String>('queueOverlayTranslation'),
                      translation: Offset(0, 1 - progress),
                      child: IgnorePointer(
                        ignoring: _dismissing,
                        child: _drag.listener(child: queueSurface),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
