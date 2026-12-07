import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// [showModalBottomSheet] with Navis' sheet fill.
///
/// The fill is [backgroundColor] or the theme's `bottomSheetTheme`, also over
/// expanded Now Playing. Every sheet in the app opens through this function
/// (`navis_modal_sheet_audit_test.dart`).
///
/// A sheet on a branch navigator sits under the floating mini-player card,
/// which the page runs under. The shell reports the card's slot as bottom
/// padding; the content is lifted by it here, in the sheet's own route context,
/// where no list between the opener and the sheet can have consumed it. Root
/// sheets and every layout without a floating card see no padding and stay
/// untouched.
Future<T?> showNavisModalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  double scrollControlDisabledMaxHeightRatio = 9 / 16,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  Offset? anchorPoint,
  AnimationStyle? sheetAnimationStyle,
  bool? requestFocus,
}) {
  final liftsAboveDock =
      Navigator.of(context, rootNavigator: useRootNavigator) !=
      Navigator.of(context, rootNavigator: true);
  return showModalBottomSheet<T>(
    context: context,
    builder: liftsAboveDock
        ? (sheetContext) => _aboveDock(sheetContext, builder)
        : builder,
    backgroundColor: backgroundColor,
    barrierLabel: barrierLabel,
    elevation: elevation,
    shape: shape,
    clipBehavior: clipBehavior,
    constraints: constraints,
    barrierColor: barrierColor,
    isScrollControlled: isScrollControlled,
    scrollControlDisabledMaxHeightRatio: scrollControlDisabledMaxHeightRatio,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: showDragHandle,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    transitionAnimationController: transitionAnimationController,
    anchorPoint: anchorPoint,
    sheetAnimationStyle:
        sheetAnimationStyle ??
        (MotionPolicy.of(context).reduceMotion
            ? AnimationStyle.noAnimation
            : null),
    requestFocus: requestFocus,
  );
}

Widget _aboveDock(BuildContext sheetContext, WidgetBuilder builder) {
  final inset = MediaQuery.paddingOf(sheetContext).bottom;
  if (inset <= 0) return builder(sheetContext);
  return Padding(
    padding: EdgeInsets.only(bottom: inset),
    child: MediaQuery.removePadding(
      context: sheetContext,
      removeBottom: true,
      child: Builder(builder: builder),
    ),
  );
}
