part of 'now_playing_screen.dart';

/// Cover above controls (Backdrop, minimal): the cover takes the height the
/// controls leave (down to [coverFloor]), slack splits around the pair.
Widget _coverControlsStack({
  required double coverCap,
  required double gap,
  required double coverFloor,
  required Widget Function(double size) cover,
  required Widget Function(double room) controls,
}) => LayoutBuilder(
  builder: (context, c) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: <Widget>[
      Flexible(
        child: LayoutBuilder(
          builder: (context, cc) {
            final size = math.min(cc.maxHeight, coverCap);
            return SizedBox.square(dimension: size, child: cover(size));
          },
        ),
      ),
      SizedBox(height: gap),
      controls(c.maxHeight - gap - coverFloor),
    ],
  ),
);

/// The desktop stage body (N5a, N5b) for Classic, Backdrop and Up Next; Just
/// the Music renders through its own quiet branch. [form] picks the
/// arrangement: the cover, the controls column (title block, chip, seek,
/// transport, actions with the volume on the column's end edge) and, for the
/// Up Next forms, the list. No vertical-drag detector: a mouse drag must not
/// collapse the stage.
Widget _desktopStageBody({
  required DesktopStageForm form,
  required BoxConstraints constraints,
  required Widget Function(double size, {({Size band, double overlap})? bleed})
  buildArtOrLyrics,
  required List<Widget> metadataTopChildren,
  required Widget transportControls,
  required Widget? actionRow,
  required VoidCallback onShowQueue,
}) {
  Widget controls(double room, double width) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: math.max(room, 0)),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ...metadataTopChildren,
            transportControls,
            const SizedBox(height: 8),
            // Radio has no action row: the volume spans the column.
            actionRow ?? const _NowPlayingEmbeddedVolumeControl(),
          ],
        ),
      ),
    ),
  );
  final room = math.max(constraints.maxHeight - 56, 0.0);
  final w = constraints.maxWidth;

  if (form == DesktopStageForm.backdrop) {
    final g = desktopStageStackGeometry(constraints.biggest, minimal: false);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(48, 8, 48, 48),
      child: _coverControlsStack(
        coverCap: g.cover,
        gap: g.gap,
        coverFloor: 200,
        cover: buildArtOrLyrics,
        controls: (r) => controls(r, g.column),
      ),
    );
  }

  final three = form == DesktopStageForm.threeColumns;
  final g = three
      ? desktopStageThreeGeometry(constraints.biggest)
      : desktopStageGeometry(constraints.biggest);
  final total =
      g.cover +
      g.gap +
      g.column +
      (three ? g.gap + desktopStageUpNextWidth : 0);
  final m = ((w - total) / 2).clamp(0.0, 48.0);
  return Padding(
    padding: EdgeInsetsDirectional.fromSTEB(m, 8, m, 48),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        SizedBox.square(dimension: g.cover, child: buildArtOrLyrics(g.cover)),
        SizedBox(width: g.gap),
        if (form == DesktopStageForm.sideBySideUpNext)
          // The list sits outside the FittedBox: inside it the height is
          // unbounded and the list would shrink the whole column.
          SizedBox(
            width: g.column,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                controls(room, g.column),
                Flexible(
                  child: NowPlayingUpNextFit(
                    maxRows: 6,
                    topGap: 24,
                    onOpenQueue: onShowQueue,
                    swipeOpens: false,
                  ),
                ),
              ],
            ),
          )
        else
          controls(room, g.column),
        if (three) ...<Widget>[
          SizedBox(width: g.gap),
          SizedBox(
            width: desktopStageUpNextWidth,
            child: Center(
              child: NowPlayingUpNextFit(
                maxRows: 10,
                onOpenQueue: onShowQueue,
                swipeOpens: false,
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

/// Rest ↔ lyrics mode (N5c): the rest stage fades out, the lyrics body fades
/// in and rises 12 px (no flight). [lyrics] null keeps the rest stage. The
/// stack is tight so the rest child gets the constraints it had before.
class _StageLyricsSwitcher extends StatelessWidget {
  const new({required this.rest, required this.lyrics});

  final Widget rest;
  final Widget? lyrics;

  static const restKey = ValueKey<String>('stageRest');
  static const lyricsKey = ValueKey<String>('stageLyrics');

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MotionPolicy.of(context).tint,
    layoutBuilder: (current, previous) =>
        Stack(fit: StackFit.expand, children: <Widget>[...previous, ?current]),
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: child.key == lyricsKey
          ? AnimatedBuilder(
              animation: animation,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, 12 * (1 - animation.value)),
                child: child,
              ),
              child: child,
            )
          : child,
    ),
    child: lyrics == null
        ? KeyedSubtree(key: restKey, child: rest)
        : KeyedSubtree(key: lyricsKey, child: lyrics!),
  );
}

/// The desktop stage in lyrics mode (N5c), one layout for all four stored
/// layouts: Cover Stays shrinks the rest cover in place with the title block
/// under it and the lyrics beside it (a header replaces the cover when the
/// stage is narrow); Immersive has no cover, lyrics over the backdrop. Both end
/// in the bottom [strip]. Geometry is [desktopLyricsGeometry]'s, in body px.
Widget _desktopLyricsBody({
  required BoxConstraints constraints,
  required bool immersive,
  required double stripHeight,
  required Widget Function(DesktopLyricsGeometry g) lyrics,
  required Widget Function(double size) cover,
  required Widget title,
  required Widget? chip,
  required Widget strip,
}) {
  final g = desktopLyricsGeometry(
    constraints.biggest,
    immersive: immersive,
    strip: stripHeight,
  );
  final h = constraints.maxHeight;
  return Stack(
    children: <Widget>[
      PositionedDirectional(
        start: g.lyricsLeft,
        top: g.lyricsTop,
        width: g.lyricsWidth,
        height: math.max(g.lyricsBottom - g.lyricsTop, 0),
        child: lyrics(g),
      ),
      if (g.cover)
        PositionedDirectional(
          start: g.coverRect.left,
          top: g.coverRect.top,
          width: g.coverRect.width,
          height: g.coverRect.height,
          child: cover(g.coverRect.width),
        ),
      if (g.showTitle)
        PositionedDirectional(
          start: g.titleLeft,
          top: g.titleTop,
          width: g.titleWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(h - stripHeight - 16 - g.titleTop, 0),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.topStart,
              child: SizedBox(
                width: g.titleWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    title,
                    if (chip != null && g.cover) ...<Widget>[
                      const SizedBox(height: 8),
                      chip,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      PositionedDirectional(
        start: 0,
        end: 0,
        bottom: 0,
        height: stripHeight,
        child: strip,
      ),
    ],
  );
}

/// The bottom strip of lyrics mode: the surface and top hairline of the
/// desktop player bar, [stripHeight] tall. Cover Stays (72): transport, a
/// seek bar with the times, the actions and the volume. Immersive (80): a 48 px
/// cover with the title, a centred quiet transport over the seek bar, the
/// actions and the volume. Each cluster scales down rather than overflow.
class _DesktopLyricsStrip extends StatelessWidget {
  const new({
    required this.immersive,
    required this.height,
    required this.transport,
    required this.seek,
    required this.actions,
    required this.volume,
    this.thumb,
    this.title,
    this.artist,
  });

  final bool immersive;
  final double height;
  final Widget transport;
  final Widget seek;
  final Widget actions;
  final Widget volume;
  final Widget? thumb;
  final String? title;
  final String? artist;

  static const _actionsWidth = 228.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final barColor = NavisColorStyleData.of(context).oled
        ? colors.surface
        : Color.alphaBlend(
            colors.primary.withValues(alpha: 0.024),
            colors.surfaceContainerLow,
          );
    return Container(
      key: const ValueKey<String>('stageLyricsStrip'),
      height: height,
      decoration: BoxDecoration(
        color: barColor,
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final big = w >= 1400;
          final volumeWidth = w >= 1300 ? 160.0 : 112.0;
          final end = Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(width: _actionsWidth, child: actions),
              const SizedBox(width: 16),
              SizedBox(width: volumeWidth, child: volume),
            ],
          );
          final endWidth = _actionsWidth + 16 + volumeWidth;
          if (!immersive) {
            const transportWidth = 344.0;
            const seekMin = 120.0;
            const needed = 24 + transportWidth + 24 + seekMin + 24 + 0 + 24;
            final width = math.max(w, needed + endWidth);
            return FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: width,
                height: height,
                child: Row(
                  children: <Widget>[
                    const SizedBox(width: 24),
                    SizedBox(width: transportWidth, child: transport),
                    const SizedBox(width: 24),
                    Expanded(child: seek),
                    const SizedBox(width: 24),
                    end,
                    const SizedBox(width: 24),
                  ],
                ),
              ),
            );
          }
          final edge = big ? 96.0 : 48.0;
          final endMargin = big ? 48.0 : 32.0;
          final startZone = big ? 240.0 : 224.0;
          final left = edge + startZone + 24;
          final right = endMargin + endWidth + 24;
          final room = w - left - right;
          // True centre when the zones leave the room, else the leftover box.
          final centredWidth = math.min(720.0, w - 2 * math.max(left, right));
          final centre = Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[transport, seek],
          );
          return Stack(
            children: <Widget>[
              PositionedDirectional(
                start: edge,
                width: startZone,
                top: 0,
                bottom: 0,
                child: Row(
                  children: <Widget>[
                    SizedBox.square(dimension: 48, child: thumb),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            title ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleMedium?.copyWith(
                              height: 22 / 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            artist ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(
                              height: 20 / 14,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (centredWidth >= 240)
                Positioned.fill(
                  child: Center(
                    child: SizedBox(
                      width: centredWidth,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(width: centredWidth, child: centre),
                      ),
                    ),
                  ),
                )
              else
                PositionedDirectional(
                  start: left,
                  width: math.max(room, 0),
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: math.max(room, 160),
                        child: centre,
                      ),
                    ),
                  ),
                ),
              PositionedDirectional(
                end: endMargin,
                top: 0,
                bottom: 0,
                child: Center(child: end),
              ),
            ],
          );
        },
      ),
    );
  }
}
