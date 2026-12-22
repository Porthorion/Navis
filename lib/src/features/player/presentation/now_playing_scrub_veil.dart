import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/scrub_lyric_line.dart';
import 'package:navis/src/providers/app_providers.dart'
    show nowPlayingArtShapeProvider;
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/format_utils.dart';

/// The scrub overlay (#1323): while the seek bar is dragged, a dark veil over
/// the art with the target time large. Fades out on release. Decorative: the
/// seek bar announces the position, so it is hidden from screen readers and
/// ignores touches.
///
/// Fills its parent, clipped to the Now Playing art shape (square when
/// [ignoreArtShape], the Cover First band). [bottomInset] keeps the readout
/// clear of controls that overlap the art's lower edge.
class NowPlayingScrubVeil extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.scrub,
    this.ignoreArtShape = false,
    this.bottomInset = 0,
    this.songId,
  });

  final ValueListenable<NowPlayingScrub?> scrub;
  final bool ignoreArtShape;
  final double bottomInset;

  /// The song whose synced lyric line (#1422) shows under the time; null
  /// shows the time alone.
  final String? songId;

  @override
  ConsumerState<NowPlayingScrubVeil> createState() => _ScrubVeilState();
}

class _ScrubVeilState extends ConsumerState<NowPlayingScrubVeil> {
  /// The last scrub shown, kept while the veil fades out.
  NowPlayingScrub? _last;

  /// The song when [_last] was shown: the fade-out must not look up the new
  /// song's line after a song change.
  String? _lastSongId;

  @override
  void initState() {
    super.initState();
    _last = widget.scrub.value;
    _lastSongId = widget.songId;
    widget.scrub.addListener(_changed);
  }

  @override
  void didUpdateWidget(NowPlayingScrubVeil oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrub != widget.scrub) {
      oldWidget.scrub.removeListener(_changed);
      widget.scrub.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.scrub.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final value = widget.scrub.value;
    setState(() {
      if (value != null) {
        _last = value;
        _lastSongId = widget.songId;
      } else if (MotionPolicy.of(context).reduceMotion) {
        _last = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scrub = _last;
    if (scrub == null) return const SizedBox.shrink();
    final active = widget.scrub.value != null;
    final theme = Theme.of(context);
    const onScrim = Colors.white;
    final scrimColor = NavisColorStyleData.of(context).artworkScrim;
    final shape = ref.watch(nowPlayingArtShapeProvider);
    return Positioned.fill(
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: LayoutBuilder(
            builder: (context, c) => ClipRRect(
              borderRadius: widget.ignoreArtShape
                  ? BorderRadius.zero
                  : artworkBorderRadius(shape, extent: c.biggest.shortestSide),
              child: AnimatedOpacity(
                key: const ValueKey<String>('nowPlayingScrubVeil'),
                opacity: active ? 1 : 0,
                duration: MotionPolicy.of(context).surface,
                onEnd: () {
                  if (widget.scrub.value == null) {
                    setState(() => _last = null);
                  }
                },
                child: ColoredBox(
                  color: scrimColor.withValues(alpha: 0.55),
                  child: Padding(
                    padding: EdgeInsets.only(bottom: widget.bottomInset),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          // 112 sp (2.5x displayMedium), scaled down to fit
                          // h:mm:ss and large text.
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: NavisSpace.md,
                            ),
                            child: FittedBox(
                              child: Text(
                                formatDuration(scrub.target, showHours: true),
                                key: const ValueKey<String>(
                                  'nowPlayingScrubTime',
                                ),
                                textDirection: TextDirection.ltr,
                                style: theme.textTheme.displayMedium?.copyWith(
                                  color: onScrim,
                                  fontSize:
                                      (theme
                                              .textTheme
                                              .displayMedium
                                              ?.fontSize ??
                                          45) *
                                      2.5,
                                  letterSpacing: -2.2,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (_lastSongId != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                NavisSpace.md,
                                NavisSpace.sm,
                                NavisSpace.md,
                                0,
                              ),
                              child: ScrubLyricLine(
                                songId: _lastSongId!,
                                target: scrub.target,
                                color: onScrim,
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
}

/// The title block while lyrics are open (schema 141): a seek drag fades
/// [child] out and the target time in, inside the child's own box, so nothing
/// moves. The time is hidden from screen readers (the seek bar announces the
/// position); the title stays readable. Off ([enabled] false), it is [child].
class NowPlayingSeekTime extends StatelessWidget {
  const new({
    super.key,
    required this.scrub,
    required this.enabled,
    required this.child,
    this.startAligned = false,
  });

  final ValueListenable<NowPlayingScrub?> scrub;
  final bool enabled;
  final bool startAligned;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = MotionPolicy.of(context).surface;
    final style = Theme.of(context).textTheme.displayMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    return SizedBox(
      // A shrink-wrapped short title must not squash the time.
      width: enabled ? double.infinity : null,
      child: ValueListenableBuilder<NowPlayingScrub?>(
        valueListenable: scrub,
        child: child,
        builder: (context, value, child) {
          final target = enabled ? value?.target : null;
          return Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              AnimatedOpacity(
                key: const ValueKey<String>('nowPlayingSeekTimeTitle'),
                opacity: target == null ? 1 : 0,
                duration: duration,
                alwaysIncludeSemantics: true,
                child: child,
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: AnimatedSwitcher(
                      duration: duration,
                      // Fill the block, so the time can sit at its start.
                      layoutBuilder: (current, previous) => Stack(
                        fit: StackFit.expand,
                        children: <Widget>[...previous, ?current],
                      ),
                      child: target == null
                          ? const SizedBox.shrink()
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: startAligned
                                  ? AlignmentDirectional.centerStart
                                  : Alignment.center,
                              child: Text(
                                formatDuration(target, showHours: true),
                                key: const ValueKey<String>(
                                  'nowPlayingSeekTime',
                                ),
                                textDirection: TextDirection.ltr,
                                style: style,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
