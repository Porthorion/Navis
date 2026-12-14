import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// The parts of Now Playing that rise in together as the phone sheet opens.
enum NowPlayingEntranceGroup { cover, meta, transport, actions }

/// Opacity, rise (px, downwards at 0) and scale of [group] at sheet progress
/// [p]. Each group runs over its own slice of the open; at the end of the
/// slice the result is exactly `(1, 0, 1)`. The cover starts the moment the
/// mini player is gone, the text rows follow from 0.6. Reduced motion keeps only the
/// opacity change.
({double opacity, double dy, double scale}) nowPlayingEntranceAt(
  double p,
  NowPlayingEntranceGroup group, {
  required bool reduceMotion,
}) {
  final (a, b, rise, coverScale) = switch (group) {
    NowPlayingEntranceGroup.cover => (
      ExpandablePlayerSheet.edgeFade,
      0.5,
      0.0,
      true,
    ),
    NowPlayingEntranceGroup.meta => (0.6, 1.0, 12.0, false),
    NowPlayingEntranceGroup.transport => (0.6, 0.9, 16.0, false),
    NowPlayingEntranceGroup.actions => (0.7, 1.0, 16.0, false),
  };
  final t = Easing.emphasizedDecelerate.transform(
    ((p - a) / (b - a)).clamp(0.0, 1.0),
  );
  return (
    opacity: t,
    dy: reduceMotion ? 0 : rise * (1 - t),
    scale: reduceMotion || !coverScale ? 1 : 1 - 0.02 * (1 - t),
  );
}

/// Applies [nowPlayingEntranceAt] to [child] from the enclosing
/// [ExpandablePlayerSheet]'s progress. Outside a sheet (rail, desktop stage,
/// plain pumps) it returns [child] itself: no wrapper, no layers.
class NowPlayingEntrance extends StatelessWidget {
  const new({required this.group, required this.child, super.key});

  final NowPlayingEntranceGroup group;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final progress = ExpandablePlayerSheet.progressOf(context);
    if (progress == null) return child;
    final reduceMotion = MotionPolicy.of(context).reduceMotion;
    return AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (context, child) {
        final f = nowPlayingEntranceAt(
          progress.value,
          group,
          reduceMotion: reduceMotion,
        );
        return Opacity(
          key: ValueKey<String>('nowPlayingEntrance.${group.name}'),
          opacity: f.opacity,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.translationValues(0, f.dy, 0)
              ..scaleByDouble(f.scale, f.scale, 1, 1),
            child: child,
          ),
        );
      },
    );
  }
}
