import 'dart:async';

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_anchored_popover.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/providers/app_providers.dart' show nowProvider;
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// When the server was confirmed unreachable, or null while it is not. Every
/// glyph shows its arrival label only for what is left of
/// [OfflineArrival.window] since then, so a page entered a moment after the
/// outage began does not replay it.
final offlineArrivalProvider = NotifierProvider<OfflineArrival, DateTime?>(
  OfflineArrival.new,
);

class OfflineArrival extends Notifier<DateTime?> {
  static const window = Duration(milliseconds: 2600);

  @override
  DateTime? build() {
    ref.listen(
      serverReachabilityControllerProvider.select((s) => s.status),
      (_, next) => state = next == ServerReachabilityStatus.offline
          ? ref.read(nowProvider)()
          : null,
    );
    return ref.read(serverReachabilityControllerProvider).status ==
            ServerReachabilityStatus.offline
        ? ref.read(nowProvider)()
        : null;
  }
}

/// What every [OfflineGlyph] shows, published once by [OfflineGlyphScopeHost]
/// above the navigator so headers on any route (pushed pages, Now Playing)
/// read it without each watching the reachability controller. No scope means
/// no glyph, so screens in isolation need no reachability setup.
class OfflineGlyphScope extends InheritedWidget {
  const new({
    super.key,
    required this.offline,
    this.arrivedAt,
    required super.child,
  });

  /// Signed in and confirmed offline.
  final bool offline;

  /// When this outage began; the "Offline" label shows for its first 2.6 s.
  final DateTime? arrivedAt;

  static OfflineGlyphScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OfflineGlyphScope>();

  @override
  bool updateShouldNotify(OfflineGlyphScope old) =>
      offline != old.offline || arrivedAt != old.arrivedAt;
}

/// The single place that watches reachability for the glyphs.
class OfflineGlyphScopeHost extends ConsumerWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline =
        ref.watch(serverConfigStateProvider).asData?.value != null &&
        ref.watch(
          serverReachabilityControllerProvider.select(
            (s) => s.status == ServerReachabilityStatus.offline,
          ),
        );
    return OfflineGlyphScope(
      offline: offline,
      arrivedAt: offline ? ref.watch(offlineArrivalProvider) : null,
      child: child,
    );
  }
}

/// The "Offline" pill beside the glyph; leaves when its [remaining] arrival
/// time is up.
class _ArrivalLabel extends StatefulWidget {
  const new({required this.remaining});

  final Duration remaining;

  @override
  State<_ArrivalLabel> createState() => _ArrivalLabelState();
}

class _ArrivalLabelState extends State<_ArrivalLabel> {
  late final Timer _timer;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.remaining, () => setState(() => _done = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_done) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: NavisShapeData.of(context).controlShape,
          color: scheme.surfaceContainerHigh,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Text(
            AppLocalizations.of(context)!.serverOfflineChip,
            maxLines: 1,
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// The offline glyph: a fixed 40 dp box that is always laid out (invisible
/// when online), so the glyph fading in or out never moves a title, icon or
/// destination around it. Headers place it with the 40 dp reserve at the
/// title's trailing end; the desktop sidebar overlays it in its own strip.
///
/// Shows only when signed in and confirmed offline. Tap retries now (a
/// spinner replaces the icon) and, if the server is still unreachable,
/// opens the details card; long press, secondary click, Shift+F10 and the
/// context-menu key open the card directly.
class OfflineGlyph extends ConsumerStatefulWidget {
  const new({super.key, this.labelTrailing = false, this.iconColor});

  /// The arrival label grows towards the end side instead of the start side;
  /// for a glyph that sits at the start edge (the sidebar).
  final bool labelTrailing;

  /// Icon and spinner colour; defaults to `onSurfaceVariant`. Set on a bar
  /// drawn over art so the glyph matches its neighbouring buttons.
  final Color? iconColor;

  static const double reserve = 40;
  static const Key glyphKey = ValueKey<String>('offlineGlyph');
  static const Key cardKey = ValueKey<String>('offlineGlyphCard');
  static const Key spinnerKey = ValueKey<String>('offlineGlyphSpinner');

  @override
  ConsumerState<OfflineGlyph> createState() => _OfflineGlyphState();
}

class _OfflineGlyphState extends ConsumerState<OfflineGlyph> {
  bool _retrying = false;
  bool _cardOpen = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await ref.read(serverReachabilityControllerProvider.notifier).retryNow();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
    if (!mounted) return;
    if (ref.read(serverReachabilityControllerProvider).status ==
        ServerReachabilityStatus.offline) {
      _showCard();
    }
  }

  void _showCard() {
    if (_cardOpen) return;
    _cardOpen = true;
    unawaited(
      showDesktopAnchoredPopover<void>(
        anchorContext: context,
        width: 320,
        builder: (_) => _OfflineCard(onViewDownloads: _viewDownloads),
      ).whenComplete(() => _cardOpen = false),
    );
  }

  void _viewDownloads() {
    if (!mounted) return;
    NavService.openLibrarySection(context, ref, LibrarySection.downloaded);
  }

  @override
  Widget build(BuildContext context) {
    final visible = OfflineGlyphScope.maybeOf(context)?.offline ?? false;
    final l10n = AppLocalizations.of(context)!;
    final motion = MotionPolicy.of(context);
    return SizedBox.square(
      dimension: OfflineGlyph.reserve,
      child: AnimatedSwitcher(
        duration: motion.surface,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.8, end: 1).animate(animation),
            child: child,
          ),
        ),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: <Widget>[...previous, ?current],
        ),
        child: visible
            ? _glyph(context, l10n)
            : const SizedBox.shrink(key: ValueKey<String>('offlineGlyphNone')),
      ),
    );
  }

  Widget _glyph(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final arrivedAt = OfflineGlyphScope.maybeOf(context)?.arrivedAt;
    final remaining = arrivedAt == null
        ? Duration.zero
        : OfflineArrival.window - ref.read(nowProvider)().difference(arrivedAt);
    final button = CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f10, shift: true): _showCard,
        const SingleActivator(LogicalKeyboardKey.contextMenu): _showCard,
      },
      child: Tooltip(
        message: l10n.serverOfflineChip,
        excludeFromSemantics: true,
        // Hover only: a long press opens the card.
        triggerMode: TooltipTriggerMode.manual,
        child: InkResponse(
          key: OfflineGlyph.glyphKey,
          onTap: _retry,
          onLongPress: _showCard,
          onSecondaryTap: _showCard,
          enableFeedback: false,
          radius: OfflineGlyph.reserve / 2,
          child: SizedBox.square(
            dimension: OfflineGlyph.reserve,
            child: Center(
              child: _retrying
                  ? SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        key: OfflineGlyph.spinnerKey,
                        strokeWidth: 2,
                        color: widget.iconColor ?? scheme.onSurfaceVariant,
                      ),
                    )
                  : Icon(
                      Icons.cloud_off_rounded,
                      size: 20,
                      color: widget.iconColor ?? scheme.onSurfaceVariant,
                    ),
            ),
          ),
        ),
      ),
    );
    final label = remaining > Duration.zero
        ? _ArrivalLabel(remaining: remaining)
        : null;
    return Semantics(
      button: true,
      label: l10n.offlineGlyphRetry,
      onTap: _retry,
      customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
        CustomSemanticsAction(label: l10n.offlineGlyphShowDetails): _showCard,
      },
      excludeSemantics: true,
      // The label overflows the 40 dp reserve towards free space, drawn over
      // it, so it never takes layout room from its neighbours.
      child: OverflowBox(
        minWidth: 0,
        maxWidth: double.infinity,
        alignment: widget.labelTrailing
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!widget.labelTrailing) ?label,
            button,
            if (widget.labelTrailing) ?label,
          ],
        ),
      ),
    );
  }
}

/// A page title with the glyph's 40 dp reserve at its end. The glyph overlays
/// the reserve, so a title shorter than 40 dp keeps its own row height and
/// nothing below it moves.
class OfflineGlyphTitle extends StatelessWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    alignment: AlignmentDirectional.centerEnd,
    children: <Widget>[
      Padding(
        padding: const EdgeInsetsDirectional.only(end: OfflineGlyph.reserve),
        child: Align(alignment: AlignmentDirectional.centerStart, child: child),
      ),
      const PositionedDirectional(
        end: 0,
        top: 0,
        bottom: 0,
        child: SizedBox(
          width: OfflineGlyph.reserve,
          child: OverflowBox(
            minHeight: 0,
            maxHeight: OfflineGlyph.reserve,
            child: OfflineGlyph(),
          ),
        ),
      ),
    ],
  );
}

class _OfflineCard extends ConsumerStatefulWidget {
  const new({required this.onViewDownloads});

  final VoidCallback onViewDownloads;

  @override
  ConsumerState<_OfflineCard> createState() => _OfflineCardState();
}

class _OfflineCardState extends ConsumerState<_OfflineCard> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await ref.read(serverReachabilityControllerProvider.notifier).retryNow();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  String? _lastOnline(BuildContext context, DateTime? at) {
    if (at == null) return null;
    final material = MaterialLocalizations.of(context);
    final time = material.formatTimeOfDay(TimeOfDay.fromDateTime(at));
    final now = DateTime.now();
    final today =
        at.year == now.year && at.month == now.month && at.day == now.day;
    return AppLocalizations.of(context)!.offlineCardLastOnline(
      today ? time : '${material.formatShortDate(at)}, $time',
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(serverReachabilityControllerProvider.select((s) => s.status), (
      _,
      next,
    ) {
      if (next == ServerReachabilityStatus.online) {
        Navigator.of(context, rootNavigator: true).maybePop();
      }
    });
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final lastOnline = _lastOnline(
      context,
      ref.watch(
        serverReachabilityControllerProvider.select((s) => s.lastOnlineAt),
      ),
    );
    return Padding(
      key: OfflineGlyph.cardKey,
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(l10n.serverOfflineChip, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(l10n.offlineCardBody, style: theme.textTheme.bodyMedium),
          if (lastOnline != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              lastOnline,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: <Widget>[
              FilledButton.tonal(
                onPressed: _retrying ? null : _retry,
                child: _retrying
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.offlineCardRetry),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(context, rootNavigator: true).pop();
                  widget.onViewDownloads();
                },
                child: Text(l10n.offlineCardViewDownloads),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
