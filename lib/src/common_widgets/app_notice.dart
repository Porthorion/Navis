import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/theme/motion_policy.dart';

import 'package:navis/src/features/settings/domain/app_notice_category.dart';
export 'package:navis/src/features/settings/domain/app_notice_category.dart';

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
    this.category,
  });

  final int id;
  final String message;
  final AppNoticeLevel level;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final AppNoticeCategory? category;
}

class AppNoticeController extends ChangeNotifier {
  AppNoticeData? get notice => _notice;
  AppNoticeData? _notice;

  Timer? _dismissTimer;
  int _nextId = 0;
  Duration _remaining = Duration.zero;
  bool _paused = false;
  bool _disposed = false;

  /// Categories whose notices are dropped; the shell sets it from settings.
  Set<AppNoticeCategory> muted = const {};

  // The remaining time is spent in short steps so a pause keeps it without a
  // wall clock (which the widget tests cannot fake); it loses at most a step.
  static const _step = Duration(milliseconds: 100);

  /// [duration] defaults to 4 s, or 6 s when the notice carries an action.
  void show({
    required String message,
    AppNoticeLevel level = AppNoticeLevel.info,
    Duration? duration,
    bool replaceCurrent = true,
    String? actionLabel,
    VoidCallback? onAction,
    AppNoticeCategory? category,
  }) {
    if (_disposed ||
        message.trim().isEmpty ||
        (category != null && muted.contains(category))) {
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
    _dismissTimer = null;
    _paused = false;
    _remaining =
        duration ??
        Duration(seconds: actionLabel != null && onAction != null ? 6 : 4);
    _notice = AppNoticeData(
      id: ++_nextId,
      message: message,
      level: level,
      duration: _remaining,
      actionLabel: actionLabel,
      onAction: onAction,
      category: category,
    );
    notifyListeners();
    if (level != AppNoticeLevel.error) {
      _countDown();
    }
  }

  void _countDown() {
    final step = _remaining < _step ? _remaining : _step;
    _dismissTimer = Timer(step, () {
      _remaining -= step;
      _remaining > Duration.zero ? _countDown() : dismiss();
    });
  }

  /// Holds the countdown while a person is reading or reaching the notice.
  /// No-op for errors (no timer) and when nothing shows.
  void pause() {
    if (_disposed || _paused || _dismissTimer == null) {
      return;
    }
    _paused = true;
    _dismissTimer!.cancel();
  }

  void resume() {
    if (_disposed || !_paused) {
      return;
    }
    _paused = false;
    _countDown();
  }

  /// Closes the notice on screen only if it is of [category].
  void dismissCategory(AppNoticeCategory category) {
    if (_notice?.category == category) {
      dismiss();
    }
  }

  void dismiss() {
    if (_disposed) {
      return;
    }
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _paused = false;
    if (_notice == null) {
      return;
    }
    _notice = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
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
  Duration? duration,
  bool replaceCurrent = true,
  String? actionLabel,
  VoidCallback? onAction,
  AppNoticeCategory? category,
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
    category: category,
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

class AppNoticeHost extends StatefulWidget {
  const new({
    required this.controller,
    this.topOffset = 12,
    this.bottomOffset,
    super.key,
  });

  final AppNoticeController controller;
  final double topOffset;

  /// When set, notices sit this far above the bottom edge instead of at the
  /// top: above the player bar on desktop, above the dock on a phone. While
  /// the keyboard is up they stay above it, and move to the top only when
  /// the focused field sits in the toast's band.
  final double? bottomOffset;

  @override
  State<AppNoticeHost> createState() => _AppNoticeHostState();
}

class _AppNoticeHostState extends State<AppNoticeHost> {
  /// The toast's band: its 48 dp height plus a 16 dp margin.
  static const _bandHeight = 48.0 + 16;

  bool _flipTop = false;
  bool _keyboardUp = false;
  double _bottom = 0;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_syncFlip);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_syncFlip);
    super.dispose();
  }

  /// Whether the focused text field overlaps the band above the resting
  /// bottom edge. Only evaluated while the keyboard is up.
  bool _focusInBand() {
    final focus = FocusManager.instance.primaryFocus;
    final field = focus?.context?.findRenderObject();
    final host = context.findRenderObject();
    // Only a text field counts: a page-wide focus scope or the toast's own
    // button would flip the toast (and flip it back).
    if (!_keyboardUp ||
        field is! RenderBox ||
        host is! RenderBox ||
        !field.hasSize ||
        !host.hasSize ||
        focus!.context!.findAncestorWidgetOfExactType<EditableText>() == null) {
      return false;
    }
    final box = host.localToGlobal(Offset.zero) & host.size;
    return focus.rect.overlaps(
      Rect.fromLTRB(
        box.left,
        box.bottom - _bottom - _bandHeight,
        box.right,
        box.bottom - _bottom,
      ),
    );
  }

  void _syncFlip() {
    final flip = _focusInBand();
    if (mounted && flip != _flipTop) {
      setState(() => _flipTop = flip);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaPadding = MediaQuery.paddingOf(context);
    final bottomOffset = widget.bottomOffset;
    // The shell resizes for the keyboard and strips it from MediaQuery, so
    // its bottom anchor already rides above it; a host that does not resize
    // (the login screens) still sees the inset, which is added instead.
    _keyboardUp = View.of(context).viewInsets.bottom > 0;
    _bottom =
        mediaPadding.bottom +
        (bottomOffset ?? 0) +
        MediaQuery.viewInsetsOf(context).bottom;
    if (!_keyboardUp) {
      _flipTop = false;
    } else if (bottomOffset != null) {
      // The host's box is only known after layout.
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncFlip());
    }
    final atTop = bottomOffset == null || _flipTop;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return Align(
      alignment: atTop ? Alignment.topCenter : Alignment.bottomCenter,
      child: Padding(
        padding: atTop
            ? EdgeInsets.only(
                top: mediaPadding.top + widget.topOffset,
                left: 12,
                right: 12,
              )
            : EdgeInsets.only(bottom: _bottom, left: 12, right: 12),
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final motion = MotionPolicy.of(context);
            final notice = widget.controller.notice;
            return AnimatedSwitcher(
              // Reduced motion keeps a short crossfade and drops the travel.
              duration: motion.reduceMotion ? motion.track : motion.surface,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: motion.reduceMotion
                    ? child
                    : AnimatedBuilder(
                        animation: animation,
                        builder: (context, child) => Transform.translate(
                          offset: Offset(
                            0,
                            (1 - animation.value) * (atTop ? -12 : 12),
                          ),
                          child: child,
                        ),
                        child: child,
                      ),
              ),
              child: notice == null
                  ? const SizedBox.shrink()
                  : _NoticePill(
                      key: ValueKey<int>(notice.id),
                      notice: notice,
                      fromBottom: !atTop,
                      wide: wide,
                      onDismissed: widget.controller.dismiss,
                      // A pill fading out must not release its successor.
                      onHold: (held) {
                        if (widget.controller.notice?.id != notice.id) {
                          return;
                        }
                        held
                            ? widget.controller.pause()
                            : widget.controller.resume();
                      },
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _NoticePill extends StatefulWidget {
  const new({
    required this.notice,
    required this.fromBottom,
    required this.wide,
    required this.onDismissed,
    required this.onHold,
    super.key,
  });

  final AppNoticeData notice;

  /// Whether the toast rests at the bottom, so a swipe down dismisses it.
  final bool fromBottom;

  /// A wide window hugs the content (at most 480); a phone stretches.
  final bool wide;
  final VoidCallback onDismissed;

  /// Called with whether the notice is being hovered, focused or read by a
  /// screen reader; the countdown holds meanwhile.
  final ValueChanged<bool> onHold;

  @override
  State<_NoticePill> createState() => _NoticePillState();
}

class _NoticePillState extends State<_NoticePill> {
  bool _hover = false;
  bool _focus = false;
  // Screen-reader focus sits on the pill or the action; the hold lasts while
  // either has it.
  int _reader = 0;
  bool _held = false;

  /// One source letting go (hover exit) must not release another (focus).
  void _hold({bool? hover, bool? focus, int readerDelta = 0}) {
    _hover = hover ?? _hover;
    _focus = focus ?? _focus;
    _reader = math.max(0, _reader + readerDelta);
    final held = _hover || _focus || _reader > 0;
    if (held != _held) {
      _held = held;
      widget.onHold(held);
    }
  }

  @override
  void dispose() {
    // A host torn down mid-hold must not leave the controller paused forever.
    if (_held) {
      widget.onHold(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = widget.notice;
    final onDismissed = widget.onDismissed;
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

    return MouseRegion(
      onEnter: (_) => _hold(hover: true),
      onExit: (_) => _hold(hover: false),
      child: Focus(
        skipTraversal: true,
        canRequestFocus: false,
        onFocusChange: (focused) => _hold(focus: focused),
        child: Semantics(
          container: true,
          liveRegion: true,
          button: !isError,
          label: notice.message,
          onTap: isError ? null : onDismissed,
          onDidGainAccessibilityFocus: () => _hold(readerDelta: 1),
          onDidLoseAccessibilityFocus: () => _hold(readerDelta: -1),
          child: Dismissible(
            key: ValueKey<(String, int)>(('h', notice.id)),
            direction: DismissDirection.horizontal,
            onDismissed: (_) => onDismissed(),
            child: Dismissible(
              key: ValueKey<int>(notice.id),
              direction: widget.fromBottom
                  ? DismissDirection.down
                  : DismissDirection.up,
              onDismissed: (_) => onDismissed(),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: 48,
                  maxWidth: widget.wide ? 480 : double.infinity,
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
                        mainAxisSize: widget.wide
                            ? MainAxisSize.min
                            : MainAxisSize.max,
                        children: <Widget>[
                          if (icon != null) ...<Widget>[
                            Icon(icon, size: 20, color: iconColor),
                            const SizedBox(width: NavisSpace.sm),
                          ],
                          if (widget.wide)
                            Flexible(child: text)
                          else
                            Expanded(child: text),
                          if (notice.actionLabel != null &&
                              notice.onAction != null)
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
                              child: Semantics(
                                onDidGainAccessibilityFocus: () =>
                                    _hold(readerDelta: 1),
                                onDidLoseAccessibilityFocus: () =>
                                    _hold(readerDelta: -1),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 160,
                                  ),
                                  child: Text(
                                    notice.actionLabel!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                          if (isError)
                            IconButton(
                              key: const ValueKey<String>(
                                'appNoticeDismissAction',
                              ),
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
        ),
      ),
    );
  }
}
