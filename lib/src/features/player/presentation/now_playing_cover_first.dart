part of 'now_playing_screen.dart';

/// Cover First (N2b) pieces: the art band and the stack form's layout. The
/// geometry is `now_playing_cover_first_layout.dart`; the screen builds the
/// controls and picks the form.

/// The art band: the cover bleeding to its edges, a top scrim so the handle,
/// chevron and cast read on light covers, and (stack form) a fade into the
/// backdrop where the controls overlap. Keyed so tests and the layout find it.
class _CoverFirstBand extends StatelessWidget {
  const new({
    required this.buildArt,
    required this.scrim,
    required this.overlap,
    required this.fadeBottom,
  });

  /// Builds the band's content for the band's own size.
  final Widget Function(Size band) buildArt;
  final double scrim;
  final double overlap;
  final bool fadeBottom;

  @override
  Widget build(BuildContext context) => ClipRect(
    key: const ValueKey<String>('nowPlayingCoverFirstBand'),
    child: LayoutBuilder(
      builder: (context, c) {
        final art = buildArt(c.biggest);
        final h = c.maxHeight;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (fadeBottom && h > 0)
              ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: const <Color>[
                    Colors.black,
                    Colors.black,
                    Colors.transparent,
                  ],
                  stops: <double>[
                    0,
                    math.max(0, (h - overlap - 96) / h),
                    math.max(0, (h - 8) / h),
                  ],
                ).createShader(rect),
                child: art,
              )
            else
              art,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: scrim,
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          Colors.black.withValues(alpha: 0.4),
                          Colors.transparent,
                        ],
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

/// Stack form: the controls are laid out first (width [column], capped so the
/// band keeps its floor) and pinned to the bottom, the band takes what they
/// leave, plus the overlap, via [nowPlayingCoverFirstBand].
///
/// [bottomReserve] (the phone's queue sheet): the Peek panel takes `full` dp
/// of the body times the sheet's `progress`; the controls rise by it and the
/// band shrinks, so the panel never covers them. Only the layout reruns per
/// drag frame.
class _CoverFirstStackDelegate extends MultiChildLayoutDelegate {
  new({required this.tablet, required this.column, this.bottomReserve})
    : super(relayout: bottomReserve?.progress);

  static const band = 'band';
  static const controls = 'controls';

  final bool tablet;
  final double column;
  final ({ValueListenable<double> progress, double full})? bottomReserve;

  @override
  void performLayout(Size size) {
    final pad = tablet ? 24.0 : 0.0;
    final controlsSize = layoutChild(
      controls,
      BoxConstraints(
        maxWidth: column,
        maxHeight: math.max(
          size.height - pad - NowPlayingPhoneLayout.artFloorMin,
          0,
        ),
      ),
    );
    // The panel takes what the controls and the band floor leave; a body too
    // short for it lets the sheet overlay the rest instead of overflowing.
    final reserve = bottomReserve == null
        ? 0.0
        : math.min(
            bottomReserve!.progress.value * bottomReserve!.full,
            math.max(
              size.height -
                  pad -
                  controlsSize.height -
                  NowPlayingPhoneLayout.artFloorMin,
              0,
            ),
          );
    final page = Size(size.width, size.height - reserve);
    final bandHeight = nowPlayingCoverFirstBand(
      page: page,
      controls: controlsSize.height,
      tablet: tablet,
    );
    layoutChild(band, BoxConstraints.tight(Size(size.width, bandHeight)));
    positionChild(band, Offset.zero);
    positionChild(
      controls,
      Offset(
        (size.width - controlsSize.width) / 2,
        page.height - controlsSize.height - pad,
      ),
    );
  }

  @override
  bool shouldRelayout(_CoverFirstStackDelegate old) =>
      old.tablet != tablet ||
      old.column != column ||
      old.bottomReserve?.full != bottomReserve?.full ||
      old.bottomReserve?.progress != bottomReserve?.progress;
}
