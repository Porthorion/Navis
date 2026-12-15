import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';
import 'package:navis/src/features/equalizer/presentation/eq_zones.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Gain readout with one decimal ("+3.0", "-1.5", "0.0"), never "-0.0".
String eqFaderGain(double db) {
  final text = db.toStringAsFixed(1);
  if (text == '0.0' || text == '-0.0') return '0.0';
  return db > 0 ? '+$text' : text;
}

/// The whole track height is 24 dB of drag.
const _range = 24.0;
const _maxColumn = 72.0;

/// Vertical faders for Simple and 10 Bands: one column per band, always read
/// left to right. Every edit goes through the editor's graph session
/// callbacks, so a drag is one undo entry and closing mid-drag still saves.
class EqFaderBank extends StatefulWidget {
  const new({
    required this.configuration,
    required this.selected,
    required this.enabled,
    required this.onSelect,
    required this.onBegin,
    required this.onChanged,
    required this.onCommit,
    required this.onCancel,
    required this.onStep,
    this.desktop = false,
    this.onEditValue,
    super.key,
  });

  final EqConfiguration configuration;
  final int? selected;
  final bool enabled;
  final ValueChanged<int> onSelect;
  final VoidCallback onBegin;
  final ValueChanged<EqConfiguration> onChanged;
  final VoidCallback onCommit;
  final VoidCallback onCancel;

  /// A complete keyboard or screen-reader edit: the editor opens, updates and
  /// ends one session for it.
  final void Function(int index, double deltaDb) onStep;

  /// Mouse and keyboard affordances of the inline desktop editor: the wheel,
  /// the hover ring and cursors, and the value label that types a value.
  final bool desktop;

  /// Opens the number entry for a band's gain (desktop only).
  final ValueChanged<int>? onEditValue;

  @override
  State<EqFaderBank> createState() => EqFaderBankState();
}

class EqFaderBankState extends State<EqFaderBank> {
  List<FocusNode> _nodes = [];
  int? _dragIndex;
  double _dragStartY = 0;
  double _dragStartGain = 0;
  double _trackHeight = 0;
  double _dragHeight = 0;
  int? _focused;
  int? _hover;

  // A mouse-wheel session: one edit session until the wheel rests.
  Timer? _wheelTimer;
  int? _wheelIndex;
  EqConfiguration? _wheelStart;
  double _wheelGain = 0;

  // The finger that went down first owns every touch interaction until it
  // lifts: other fingers neither select, nor move, nor cancel the drag.
  int? _pointer;
  int? _pointerColumn;
  double _pointerDownY = 0;

  @override
  void initState() {
    super.initState();
    _syncNodes();
  }

  @override
  void didUpdateWidget(EqFaderBank oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.configuration.filters.length !=
        widget.configuration.filters.length) {
      _syncNodes();
    }
  }

  void _syncNodes() {
    for (final node in _nodes) {
      node.dispose();
    }
    _focused = null;
    _pointer = _pointerColumn = _dragIndex = null;
    _nodes = List.generate(
      widget.configuration.filters.length,
      (i) => FocusNode(debugLabel: 'eq-fader-$i'),
    );
  }

  @override
  void dispose() {
    _wheelTimer?.cancel();
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  double _gainFor(double start, double dy, double height) =>
      (((start - dy * _range / height).clamp(-_range, _range)) * 10)
          .roundToDouble() /
      10;

  EqConfiguration _with(int index, double gain) {
    final current = widget.configuration;
    final filters = [...current.filters];
    filters[index] = filters[index].copyWith(gainDb: gain);
    return current.copyWith(filters: filters);
  }

  void _start(int index, double y) {
    if (!widget.enabled || !widget.configuration.filters[index].usesGain) {
      return;
    }
    // A second finger never takes over a drag that is already running.
    if (_dragIndex != null) return;
    _dragIndex = index;
    _dragStartY = y;
    _dragStartGain = widget.configuration.filters[index].gainDb;
    // The page can re-lay-out under the finger (the Save button appears on
    // the first edit), so a drag keeps the scale it started with.
    _dragHeight = _trackHeight > 0 ? _trackHeight : 240;
    widget.onBegin();
  }

  void _move(int column, double y) {
    final index = _dragIndex;
    if (index == null || index != column) return;
    widget.onChanged(
      _with(index, _gainFor(_dragStartGain, y - _dragStartY, _dragHeight)),
    );
  }

  void _release(int column, {bool cancel = false}) {
    _pointer = _pointerColumn = null;
    _end(column, cancel: cancel);
  }

  void _end(int column, {bool cancel = false}) {
    if (_dragIndex != column) return;
    _dragIndex = null;
    if (cancel) {
      widget.onCancel();
    } else {
      widget.onCommit();
    }
  }

  /// One 0.5 dB step per this many scroll pixels (Shift: 0.1 dB).
  // ponytail: one constant for mouse and trackpad; calibrate per platform if a
  // notch is not one step.
  static const _wheelPixelsPerStep = 50.0;

  /// Mouse-wheel gain changes form one undo entry once the wheel rests.
  void _wheel(int index, PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        !widget.desktop ||
        !widget.enabled ||
        _dragIndex != null ||
        !widget.configuration.filters[index].usesGain) {
      return;
    }
    // Registered, so the page's scroll view does not also scroll.
    GestureBinding.instance.pointerSignalResolver.register(event, (signal) {
      final scroll = (signal as PointerScrollEvent).scrollDelta.dy;
      if (scroll == 0 || !mounted || !widget.enabled) return;
      if (_wheelIndex != null && _wheelIndex != index) _endWheel();
      if (_wheelIndex == null) {
        widget.onSelect(index);
        final start = widget.configuration;
        widget.onBegin();
        _wheelIndex = index;
        _wheelStart = start;
        _wheelGain = start.filters[index].gainDb;
      }
      final step = HardwareKeyboard.instance.isShiftPressed ? .1 : .5;
      _wheelGain = (_wheelGain - scroll / _wheelPixelsPerStep * step).clamp(
        -_range,
        _range,
      );
      widget.onChanged(_with(index, (_wheelGain * 10).roundToDouble() / 10));
      _wheelTimer?.cancel();
      _wheelTimer = Timer(const Duration(milliseconds: 450), _endWheel);
    });
  }

  /// Commits a resting wheel session before another edit starts, so its
  /// delayed commit can never end the newer session.
  void settleWheel() => _endWheel();

  void _endWheel() {
    _wheelTimer?.cancel();
    _wheelTimer = null;
    if (_wheelIndex == null) return;
    final changed = _wheelStart != widget.configuration;
    _wheelIndex = null;
    _wheelStart = null;
    if (changed) {
      widget.onCommit();
    } else {
      widget.onCancel();
    }
  }

  /// Diagnostics uses the same session callbacks as a pointer drag. [dy] is in
  /// logical pixels of the measured track (positive = down = cut).
  void dragBy(int index, double dy, {bool cancel = false}) {
    if (!widget.enabled || index >= widget.configuration.filters.length) return;
    widget.onSelect(index);
    _start(index, 0);
    if (_dragIndex == null) return;
    widget.onChanged(_with(index, _gainFor(_dragStartGain, dy, _dragHeight)));
    _end(index, cancel: cancel);
  }

  KeyEventResult _key(int index, KeyEvent event) {
    if (event is KeyUpEvent || !widget.enabled) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final fine = keyboard.isShiftPressed;
    final count = widget.configuration.filters.length;
    if (widget.desktop &&
        widget.onEditValue != null &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.f2)) {
      if (widget.configuration.filters[index].usesGain) {
        widget.onEditValue!(index);
      }
    } else if (key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.pageDown) {
      widget.onStep(index, key == LogicalKeyboardKey.pageUp ? 3 : -3);
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final step = fine ? .1 : .5;
      widget.onStep(index, key == LogicalKeyboardKey.arrowUp ? step : -step);
    } else if (key == LogicalKeyboardKey.home) {
      widget.onStep(index, -widget.configuration.filters[index].gainDb);
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      // The bank reads left to right in every locale.
      final next = index + (key == LogicalKeyboardKey.arrowRight ? 1 : -1);
      if (next < 0 || next >= count) return KeyEventResult.handled;
      widget.onSelect(next);
      _nodes[next].requestFocus();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final filters = widget.configuration.filters;
    final dense = filters.length > 5;
    final media = MediaQuery.of(context);
    final labels = dense
        ? media.copyWith(
            textScaler: media.textScaler.clamp(maxScaleFactor: 1.3),
          )
        : media;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: labels,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(
              _maxColumn,
              constraints.maxWidth / filters.length,
            );
            return Center(
              child: SizedBox(
                key: const ValueKey('eq-fader-bank'),
                width: width * filters.length,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          for (var i = 0; i < filters.length; i++)
                            SizedBox(width: width, child: _column(l10n, i)),
                        ],
                      ),
                    ),
                    _groups(l10n, width),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _column(AppLocalizations l10n, int index) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final filter = widget.configuration.filters[index];
    final selected = widget.selected == index;
    final editable = widget.enabled && filter.usesGain;
    final frequency = eqShortFrequency(filter.frequencyHz);
    final zone = eqZoneLabel(l10n, eqZoneOf(filter.frequencyHz));
    final value = '${eqFaderGain(filter.gainDb)} dB';
    final label = theme.textTheme.labelSmall!.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      slider: true,
      focusable: true,
      selected: selected,
      label: l10n.eqFaderSemantics(
        zone,
        eqNumber(filter.frequencyHz, decimals: 0),
      ),
      value: value,
      increasedValue:
          '${eqFaderGain((filter.gainDb + .5).clamp(-_range, _range))} dB',
      decreasedValue:
          '${eqFaderGain((filter.gainDb - .5).clamp(-_range, _range))} dB',
      onIncrease: editable && filter.gainDb < _range
          ? () => widget.onStep(index, .5)
          : null,
      onDecrease: editable && filter.gainDb > -_range
          ? () => widget.onStep(index, -.5)
          : null,
      child: ExcludeSemantics(
        child: Focus(
          focusNode: _nodes[index],
          onFocusChange: (focused) {
            if (focused) {
              setState(() => _focused = index);
            } else if (_focused == index) {
              setState(() => _focused = null);
            }
          },
          onKeyEvent: (_, event) => _key(index, event),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (!widget.enabled || _pointer != null) return;
              _pointer = e.pointer;
              _pointerColumn = index;
              _pointerDownY = e.position.dy;
              widget.onSelect(index);
            },
            onPointerMove: (e) {
              if (e.pointer == _pointer) _move(index, e.position.dy);
            },
            onPointerUp: (e) {
              if (e.pointer != _pointer) return;
              _release(index);
              // Not on pointer down: the desktop shell clears primary focus
              // on every down, after this listener has run.
              _nodes[index].requestFocus();
            },
            // A cancelled touch reverts the drag (the recognizer would report
            // it as an ordinary end).
            onPointerCancel: (e) {
              if (e.pointer == _pointer) _release(index, cancel: true);
            },
            onPointerSignal: widget.desktop ? (e) => _wheel(index, e) : null,
            child: MouseRegion(
              cursor: widget.desktop && editable
                  ? SystemMouseCursors.resizeUpDown
                  : MouseCursor.defer,
              onEnter: widget.desktop
                  ? (_) => setState(() => _hover = index)
                  : null,
              onExit: widget.desktop
                  ? (_) {
                      if (_hover == index) setState(() => _hover = null);
                    }
                  : null,
              child: DecoratedBox(
                key: ValueKey('eq-fader-ring-$index'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(NavisRadius.md),
                  border: widget.desktop && editable && _hover == index
                      ? Border.all(color: colors.outline)
                      : null,
                ),
                child: GestureDetector(
                  key: ValueKey('eq-fader-$index'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onVerticalDragStart: (_) {
                    if (_pointerColumn == index) _start(index, _pointerDownY);
                  },
                  onVerticalDragEnd: (_) => _end(index),
                  onVerticalDragCancel: () => _end(index, cancel: true),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: selected ? colors.surfaceContainerHigh : null,
                      borderRadius: BorderRadius.circular(NavisRadius.md),
                      border:
                          _focused == index &&
                              FocusManager.instance.highlightMode ==
                                  FocusHighlightMode.traditional
                          ? Border.all(color: colors.primary, width: 2)
                          : null,
                    ),
                    child: Opacity(
                      opacity: filter.enabled ? 1 : .4,
                      child: Column(
                        children: [
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 20,
                            width: double.infinity,
                            child: _value(
                              l10n,
                              index,
                              Text(
                                eqFaderGain(filter.gainDb),
                                maxLines: 1,
                                style: label.copyWith(
                                  color: selected
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                  fontWeight: selected ? FontWeight.w700 : null,
                                  decoration: widget.desktop && editable
                                      ? TextDecoration.underline
                                      : null,
                                  decorationStyle: TextDecorationStyle.dotted,
                                ),
                              ),
                              editable: editable,
                            ),
                          ),
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, track) {
                                _trackHeight = track.maxHeight;
                                return CustomPaint(
                                  key: ValueKey('eq-fader-track-$index'),
                                  size: Size.infinite,
                                  painter: _TrackPainter(
                                    gain: filter.gainDb,
                                    selected: selected,
                                    track: colors.outlineVariant,
                                    zero: colors.onSurfaceVariant,
                                    fill: colors.primary,
                                  ),
                                );
                              },
                            ),
                          ),
                          SizedBox(
                            height: 28,
                            child: Center(
                              child: Text(
                                frequency,
                                maxLines: 1,
                                style: label.copyWith(
                                  color: selected
                                      ? colors.onSurface
                                      : colors.onSurfaceVariant,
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
            ),
          ),
        ),
      ),
    );
  }

  /// The gain readout; on desktop a click types the value.
  Widget _value(
    AppLocalizations l10n,
    int index,
    Widget text, {
    required bool editable,
  }) {
    final fitted = FittedBox(fit: BoxFit.scaleDown, child: text);
    final onEdit = widget.onEditValue;
    if (!widget.desktop || !editable || onEdit == null) return fitted;
    return Tooltip(
      message: l10n.eqTypeValue,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('eq-fader-value-$index'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onEdit(index),
          child: fitted,
        ),
      ),
    );
  }

  /// One label per run of columns in the same zone, over a 1 px divider.
  Widget _groups(AppLocalizations l10n, double width) {
    final theme = Theme.of(context);
    final filters = widget.configuration.filters;
    final runs = <(EqZone, int)>[];
    for (final filter in filters) {
      final zone = eqZoneOf(filter.frequencyHz);
      if (runs.isNotEmpty && runs.last.$1 == zone) {
        runs.last = (zone, runs.last.$2 + 1);
      } else {
        runs.add((zone, 1));
      }
    }
    return Row(
      children: [
        for (final (zone, count) in runs)
          SizedBox(
            width: width * count,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    eqZoneLabel(l10n, zone),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Track, 0 dB line, the fill up to the thumb and the thumb. The thumb moves
/// with the finger (24 dB per track height) and pins at the ends past ±12 dB.
class _TrackPainter extends CustomPainter {
  const new({
    required this.gain,
    required this.selected,
    required this.track,
    required this.zero,
    required this.fill,
  });

  final double gain;
  final bool selected;
  final Color track;
  final Color zero;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final radius = selected ? 11.0 : 9.0;
    final mid = size.height / 2;
    final y = (mid - gain * size.height / _range)
        .clamp(radius, math.max(radius, size.height - radius))
        .toDouble();
    canvas
      ..drawLine(
        Offset(x, radius),
        Offset(x, size.height - radius),
        Paint()
          ..color = track
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round,
      )
      ..drawLine(
        Offset(x, mid),
        Offset(x, y),
        Paint()
          ..color = fill
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round,
      )
      ..drawLine(
        Offset(x - size.width * .35, mid),
        Offset(x + size.width * .35, mid),
        Paint()
          ..color = zero
          ..strokeWidth = 1.5,
      )
      ..drawCircle(Offset(x, y), radius, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.gain != gain ||
      old.selected != selected ||
      old.track != track ||
      old.zero != zero ||
      old.fill != fill;
}
