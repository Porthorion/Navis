part of 'now_playing_screen.dart';

/// Portrait phone Now Playing body: the controls are pinned to the bottom and
/// the cover and title sit above them, sized by [NowPlayingPhoneLayout].
///
/// The upper part never scrolls (a scroll view there would take the
/// swipe-down-to-dismiss drag): when even the smallest cover does not fit, it
/// is scaled down to the room left above the controls. The controls never
/// scroll or clip.
class _PhoneNowPlayingColumn extends StatelessWidget {
  const new({
    required this.layout,
    required this.art,
    required this.titleBlock,
    required this.transport,
    this.info,
    this.seek,
    this.actions,
    this.peek,
    this.lyricsBand,
    this.transportKey,
    this.actionsKey,
  });

  final NowPlayingPhoneLayout layout;
  final Widget art;
  final Widget titleBlock;
  final Widget? info;
  final Widget? seek;
  final Widget transport;
  final Widget? actions;

  /// Cover with What's Next: the Up Next panel under the controls, full width.
  /// Null keeps the Classic tree.
  final Widget? peek;

  /// LY1: the lyrics layer, filling the room above the title block (12 dp
  /// clear of it). The cover fades out under it; null keeps the cover alone.
  final Widget? lyricsBand;

  /// Cover with What's Next: mark the transport and the action row, whose
  /// bounding box is where a pull-up starts the sheet. Null leaves them bare.
  final GlobalKey? transportKey;
  final GlobalKey? actionsKey;

  @override
  Widget build(BuildContext context) {
    const inset = EdgeInsets.symmetric(
      horizontal: NowPlayingPhoneLayout.contentMargin,
    );
    return Column(
      // Tight width, so the scaled upper part below gets an exact box.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: LayoutBuilder(
            builder: (context, viewport) {
              final upper = Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(height: layout.aboveArt),
                  art,
                  SizedBox(height: layout.artToTitle),
                  Padding(
                    padding: inset,
                    // Fixed to the modelled height; each metadata line is
                    // bounded so the artist links and Live label stay visible.
                    child: SizedBox(
                      height: layout.titleBlock,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minHeight: 0,
                          maxHeight: double.infinity,
                          child: titleBlock,
                        ),
                      ),
                    ),
                  ),
                ],
              );
              final Widget body;
              var scale = 1.0;
              if (layout.scalesUpper) {
                scale = math.min(
                  1.0,
                  viewport.maxHeight /
                      (layout.aboveArt +
                          layout.artSize +
                          layout.artToTitle +
                          layout.titleBlock),
                );
                body = FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(width: viewport.maxWidth, child: upper),
                );
              } else {
                // Anything the model leaves over collects above the cover; a
                // few dp of misjudged height are clipped, never an overflow.
                body = ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.bottomCenter,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: upper,
                  ),
                );
              }
              final lyrics = lyricsBand;
              if (lyrics == null) return body;
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  body,
                  Positioned(
                    left: NowPlayingPhoneLayout.contentMargin,
                    right: NowPlayingPhoneLayout.contentMargin,
                    top: 0,
                    bottom: layout.titleBlock * scale + _lyricsBandGap,
                    child: lyrics,
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: inset,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(height: layout.afterTitle),
              ?info,
              SizedBox(height: layout.afterInfo),
              ?seek,
              SizedBox(height: layout.afterSeek),
              KeyedSubtree(key: transportKey, child: transport),
              SizedBox(height: layout.afterTransport),
            ],
          ),
        ),
        // The action row spans the full width (its slots line up with the
        // transport's outer buttons) and ends on the bottom: the safe area,
        // or the Up Next peek.
        if (actions != null) KeyedSubtree(key: actionsKey, child: actions!),
        SizedBox(height: layout.bottom),
        ?peek,
      ],
    );
  }
}
