import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

/// Shell-managed player surfaces ordered from bottom to top.
enum PlayerOverlayRoute { nowPlaying, queue }

/// Controls the stack of player surfaces shown above the main shell content.
///
/// The shell treats player UI as its own overlay stack instead of a single
/// boolean so back handling can always dismiss the top-most player surface
/// before it touches branch navigation or app exit.
class PlayerOverlayController extends Notifier<List<PlayerOverlayRoute>> {
  @override
  List<PlayerOverlayRoute> build() => const <PlayerOverlayRoute>[];

  /// Opens Now Playing under whatever is open, so a queue opened first
  /// (diagnostics, keyboard) stays on top and Back still closes it first.
  void expand() {
    if (state.contains(PlayerOverlayRoute.nowPlaying)) return;
    state = List<PlayerOverlayRoute>.unmodifiable(<PlayerOverlayRoute>[
      PlayerOverlayRoute.nowPlaying,
      ...state,
    ]);
  }

  void collapse() => _truncateFrom(PlayerOverlayRoute.nowPlaying);

  void showQueue() {
    expand();
    _push(PlayerOverlayRoute.queue);
  }

  /// Shows only the queue overlay without forcing the now-playing route.
  ///
  /// Desktop's in-place queue panel uses this so queue can be treated like a
  /// lightweight popover instead of a full now-playing transition.
  /// Programmatic callers (diagnostics) pass `haptic: false`.
  void showQueueOnly({bool haptic = true}) =>
      _push(PlayerOverlayRoute.queue, haptic: haptic);

  void hideQueue() => _truncateFrom(PlayerOverlayRoute.queue);

  bool dismissTop() {
    if (state.isEmpty) {
      return false;
    }
    // No haptic here: a close the user starts plays its one dragEnd in the
    // queue overlay's `_dismiss`, which Back reaches first and guards with
    // `_dismissing`, so this call never adds a second.
    state = List<PlayerOverlayRoute>.unmodifiable(
      state.sublist(0, state.length - 1),
    );
    return true;
  }

  void clear() => state = const <PlayerOverlayRoute>[];

  void toggle() {
    if (state.contains(PlayerOverlayRoute.nowPlaying)) {
      collapse();
    } else {
      expand();
    }
  }

  void _push(PlayerOverlayRoute route, {bool haptic = true}) {
    // Every queue open path flips the state at once, so it plays here.
    if (haptic &&
        route == PlayerOverlayRoute.queue &&
        !state.contains(PlayerOverlayRoute.queue)) {
      NavisHaptics.dragEnd(HapticCategory.playerGestures);
    }
    final next = List<PlayerOverlayRoute>.of(state)..remove(route);
    next.add(route);
    state = List<PlayerOverlayRoute>.unmodifiable(next);
  }

  void _truncateFrom(PlayerOverlayRoute route) {
    final index = state.indexOf(route);
    if (index == -1) {
      return;
    }
    state = List<PlayerOverlayRoute>.unmodifiable(state.sublist(0, index));
  }
}

final playerOverlayStackProvider =
    NotifierProvider<PlayerOverlayController, List<PlayerOverlayRoute>>(
      PlayerOverlayController.new,
    );

final playerSheetExpandedProvider = Provider<bool>((ref) {
  return ref.watch(
    playerOverlayStackProvider.select(
      (stack) => stack.contains(PlayerOverlayRoute.nowPlaying),
    ),
  );
});

final queueOverlayVisibleProvider = Provider<bool>((ref) {
  return ref.watch(
    playerOverlayStackProvider.select(
      (stack) => stack.contains(PlayerOverlayRoute.queue),
    ),
  );
});
