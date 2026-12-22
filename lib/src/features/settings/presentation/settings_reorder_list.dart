import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Rows share one height: a two-line subtitle (the phone case) makes a
/// ListTile 80, and the one-line ones and those without are held to it.
const double _rowHeight = 80;

/// What one [SettingsReorderList] row shows. A null [onChanged] locks the
/// switch.
typedef SettingsReorderRow = ({
  Widget title,
  Widget? subtitle,
  bool value,
  ValueChanged<bool>? onChanged,
  bool highlighted,
});

/// A reorderable list of switch rows, each with a drag handle.
class SettingsReorderList<T> extends StatefulWidget {
  const new({
    required this.order,
    required this.rowKey,
    required this.row,
    required this.onReorder,
    super.key,
  });

  final List<T> order;
  final Key Function(T item) rowKey;
  final SettingsReorderRow Function(BuildContext context, T item) row;
  final ValueChanged<List<T>> onReorder;

  @override
  State<SettingsReorderList<T>> createState() => _SettingsReorderListState<T>();
}

class _SettingsReorderListState<T> extends State<SettingsReorderList<T>> {
  late List<T> _localOrder;

  @override
  void initState() {
    super.initState();
    _localOrder = List<T>.of(widget.order);
  }

  @override
  void didUpdateWidget(covariant SettingsReorderList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order) {
      _localOrder = List<T>.of(widget.order);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _localOrder.length,
      onReorderStart: (_) =>
          NavisHaptics.dragStart(HapticCategory.listsAndMenus),
      onReorderEnd: (_) => NavisHaptics.dragEnd(HapticCategory.listsAndMenus),
      onReorderItem: (oldIndex, newIndex) {
        setState(() {
          final item = _localOrder.removeAt(oldIndex);
          _localOrder.insert(newIndex, item);
        });
        widget.onReorder(_localOrder);
      },
      itemBuilder: (context, index) {
        final item = _localOrder[index];
        final row = widget.row(context, item);
        return Material(
          key: widget.rowKey(item),
          borderRadius: NavisShapeData.of(context).mdAll,
          // primaryContainer is near-black in dark themes, so tint the accent.
          color: row.highlighted
              ? theme.colorScheme.primary.withValues(alpha: 0.22)
              : Colors.transparent,
          child: ListTile(
            minTileHeight: _rowHeight,
            leading: ReorderableDragStartListener(
              index: index,
              child: const Icon(Icons.drag_handle),
            ),
            title: row.title,
            subtitle: row.subtitle,
            trailing: NavisSwitch(value: row.value, onChanged: row.onChanged),
          ),
        );
      },
    );
  }
}
