part of 'now_playing_screen.dart';

/// The desktop stage body (N5a): Side by side for every stored layout. The
/// cover square, then the controls column (title block, chip, seek,
/// transport, actions with the volume on the column's end edge). No
/// vertical-drag detector: a mouse drag must not collapse the stage.
// N5b adds its forms (backdrop, three columns, minimal) as a switch here.
Widget _desktopStageBody({
  required BoxConstraints constraints,
  required Widget Function(double size, {({Size band, double overlap})? bleed})
  buildArtOrLyrics,
  required List<Widget> metadataTopChildren,
  required Widget transportControls,
  required Widget? actionRow,
}) {
  final g = desktopStageGeometry(constraints.biggest);
  final w = constraints.maxWidth;
  final m = ((w - (g.cover + g.gap + g.column)) / 2).clamp(0.0, 48.0);
  return Padding(
    padding: EdgeInsetsDirectional.fromSTEB(m, 8, m, 48),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        SizedBox.square(dimension: g.cover, child: buildArtOrLyrics(g.cover)),
        SizedBox(width: g.gap),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(constraints.maxHeight - 56, 0),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: g.column,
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
        ),
      ],
    ),
  );
}
