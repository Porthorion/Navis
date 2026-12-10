import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/theme/motion_policy.dart';

enum AppNoticeLevel { info, success, error }

/// Clone-diagnostics command for exercising the mounted global notice host.
/// Ordinary product flows call [showAppNotice] directly and never write this
/// provider.
@immutable
class AppNoticeDiagnosticsCommand {
  const new({required this.message, required this.level});

  final String message;
  final AppNoticeLevel level;
}

class AppNoticeDiagnosticsController
    extends Notifier<AppNoticeDiagnosticsCommand?> {
  @override
  AppNoticeDiagnosticsCommand? build() => null;

  void show({required String message, required AppNoticeLevel level}) {
    state = AppNoticeDiagnosticsCommand(message: message, level: level);
  }
}

final appNoticeDiagnosticsProvider =
    NotifierProvider<
      AppNoticeDiagnosticsController,
      AppNoticeDiagnosticsCommand?
    >(AppNoticeDiagnosticsController.new);

@immutable
class AppNoticeData {
  const new({
    required this.id,
    required this.message,
    required this.level,
    required this.duration,
    this.actionLabel,
    this.onAction,
  });

  final int id;
  final String message;
  final AppNoticeLevel level;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;
}

class AppNoticeController extends ChangeNotifier {
  AppNoticeData? get notice => _notice;
  AppNoticeData? _notice;

  Timer? _dismissTimer;
  int _nextId = 0;

  void show({
    required String message,
    AppNoticeLevel level = AppNoticeLevel.info,
    Duration duration = const Duration(seconds: 2),
    bool replaceCurrent = true,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (message.trim().isEmpty) {
      return;
    }
    final activeNotice = _notice;
    // A failure remains the current task until the person dismisses it or a
    // newer failure supersedes it. Routine confirmations must not erase a
    // recovery message before it can be read.
    if (activeNotice?.level == AppNoticeLevel.error &&
        level != AppNoticeLevel.error) {
      return;
    }
    if (!replaceCurrent && _notice != null) {
      return;
    }
    _dismissTimer?.cancel();
    _notice = AppNoticeData(
      id: ++_nextId,
      message: message,
      level: level,
      duration: duration,
      actionLabel: actionLabel,
      onAction: onAction,
    );
    notifyListeners();
    if (level != AppNoticeLevel.error) {
      _dismissTimer = Timer(duration, dismiss);
    }
  }

  void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (_notice == null) {
      return;
    }
    _notice = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }
}

class AppNoticeScope extends InheritedNotifier<AppNoticeController> {
  const new({required super.notifier, required super.child, super.key});

  static AppNoticeController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppNoticeScope>()
        ?.notifier;
  }
}

void showAppNotice(
  BuildContext context, {
  required String message,
  AppNoticeLevel level = AppNoticeLevel.info,
  Duration duration = const Duration(seconds: 2),
  bool replaceCurrent = true,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final controller = AppNoticeScope.maybeOf(context);
  if (controller == null) {
    return;
  }
  controller.show(
    message: message,
    level: level,
    duration: duration,
    replaceCurrent: replaceCurrent,
    actionLabel: actionLabel,
    onAction: onAction,
  );
}

class AppNoticeMessenger {
  const new _(this.context);

  factory of(BuildContext context) {
    return AppNoticeMessenger._(context);
  }

  final BuildContext context;

  void clearSnackBars() {
    final controller = AppNoticeScope.maybeOf(context);
    if (controller == null) {
      return;
    }
    controller.dismiss();
  }
}

class AppNoticeHost extends StatelessWidget {
  const new({
    required this.controller,
    this.topOffset = 12,
    this.bottomOffset,
    super.key,
  });

  final AppNoticeController controller;
  final double topOffset;

  /// When set, notices sit this far above the bottom edge instead of at the
  /// top: above the player bar on desktop, above the dock on a phone. They
  /// move back to the top while the keyboard covers the bottom (the login
  /// screens do not resize for it).
  final double? bottomOffset;

  @override
  Widget build(BuildContext context) {
    final mediaPadding = MediaQuery.paddingOf(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom > 0
        ? null
        : bottomOffset;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return Align(
      alignment: bottom == null ? Alignment.topCenter : Alignment.bottomCenter,
      child: Padding(
        padding: bottom == null
            ? EdgeInsets.only(
                top: mediaPadding.top + topOffset,
                left: 12,
                right: 12,
              )
            : EdgeInsets.only(
                bottom: mediaPadding.bottom + bottom,
                left: 12,
                right: 12,
              ),
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final motion = MotionPolicy.of(context);
            return AnimatedSwitcher(
              duration: motion.surface,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: AnimatedBuilder(
                  animation: animation,
                  builder: (context, child) => Transform.translate(
                    offset: Offset(
                      0,
                      (1 - animation.value) * (bottom == null ? -12 : 12),
                    ),
                    child: child,
                  ),
                  child: child,
                ),
              ),
              child: controller.notice == null
                  ? const SizedBox.shrink()
                  : _NoticePill(
                      key: ValueKey<int>(controller.notice!.id),
                      notice: controller.notice!,
                      fromBottom: bottom != null,
                      wide: wide,
                      onDismissed: controller.dismiss,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _NoticePill extends StatelessWidget {
  const new({
    required this.notice,
    required this.fromBottom,
    required this.wide,
    required this.onDismissed,
    super.key,
  });

  final AppNoticeData notice;

  /// Whether the toast rests at the bottom, so a swipe down dismisses it.
  final bool fromBottom;

  /// A wide window hugs the content (at most 480); a phone stretches.
  final bool wide;
  final VoidCallback onDismissed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isError = notice.level == AppNoticeLevel.error;
    // Info carries no icon; the accent check and the red icon mark the rest.
    final (icon, iconColor) = switch (notice.level) {
      AppNoticeLevel.success => (Icons.check_rounded, colorScheme.primary),
      AppNoticeLevel.error => (Icons.error_outline, colorScheme.error),
      AppNoticeLevel.info => (null, null),
    };
    final text = ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: NavisSpace.xs),
        child: Text(
          notice.message,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface,
          ),
        ),
      ),
    );

    return Semantics(
      container: true,
      liveRegion: true,
      button: !isError,
      label: notice.message,
      onTap: isError ? null : onDismissed,
      child: Dismissible(
        key: ValueKey<(String, int)>(('h', notice.id)),
        direction: DismissDirection.horizontal,
        onDismissed: (_) => onDismissed(),
        child: Dismissible(
          key: ValueKey<int>(notice.id),
          direction: fromBottom ? DismissDirection.down : DismissDirection.up,
          onDismissed: (_) => onDismissed(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: 48,
              maxWidth: wide ? 480 : double.infinity,
            ),
            child: MiniDockCard(
              key: const ValueKey<String>('appNoticePill'),
              radius: NavisShapeData.of(context).control,
              child: InkWell(
                onTap: isError ? null : onDismissed,
                child: Padding(
                  // No vertical padding: the 48 minimum height and the
                  // 48 close button set one height for every kind.
                  padding: const EdgeInsetsDirectional.only(
                    start: NavisSpace.md,
                    end: NavisSpace.xs,
                  ),
                  child: Row(
                    mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
                    children: <Widget>[
                      if (icon != null) ...<Widget>[
                        Icon(icon, size: 20, color: iconColor),
                        const SizedBox(width: NavisSpace.sm),
                      ],
                      if (wide)
                        Flexible(child: text)
                      else
                        Expanded(child: text),
                      if (notice.actionLabel != null && notice.onAction != null)
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: colorScheme.primary,
                            textStyle: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () {
                            onDismissed();
                            notice.onAction!();
                          },
                          // Capped so a long label at large text scale
                          // shortens instead of overflowing the row.
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Text(
                              notice.actionLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      if (isError)
                        IconButton(
                          key: const ValueKey<String>('appNoticeDismissAction'),
                          onPressed: onDismissed,
                          icon: const Icon(Icons.close),
                          tooltip:
                              AppLocalizations.of(context)?.updateDismiss ??
                              'Dismiss',
                        ),
                    ],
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
