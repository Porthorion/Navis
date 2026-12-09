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
