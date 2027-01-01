part of 'now_playing_screen.dart';

/// Cover First (N2b) pieces: the art band and the stack form's layout. The
/// geometry is `now_playing_cover_first_layout.dart`; the screen builds the
/// controls and picks the form.

/// The art band: the cover bleeding to its edges, a top scrim so the handle,
/// chevron and cast read on light covers, and (stack form) a fade into the
/// backdrop where the controls overlap. Keyed so tests and the layout find it.
///
/// [cardSide] (Full Cover, #1380) says whether the band's content is the
/// square card for a content size; then there is no fade and no scrim, the
/// card sits on the backdrop. [topInset] (Push Status Bar Down) keeps the
/// band's content below the status bar, [strip] filling the inset.
class _CoverFirstBand extends StatelessWidget {
  const new({
    required this.buildArt,
    required this.scrim,
    required this.overlap,
    required this.fadeBottom,
    this.cardSide,
    this.topInset = 0,
    this.strip,
  });

  /// Builds the band's content for the content's own size and the card's
  /// side (null: the bleed art).
  final Widget Function(Size band, double? cardSide) buildArt;
  final double scrim;
  final double overlap;
  final bool fadeBottom;
  final double? Function(Size band)? cardSide;
  final double topInset;
  final Widget? strip;

  @override
  Widget build(BuildContext context) {
    final content = LayoutBuilder(
      builder: (context, c) {
        final side = cardSide?.call(c.biggest);
        final art = buildArt(c.biggest, side);
        final h = c.maxHeight;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (fadeBottom && h > 0 && side == null)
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
            if (side == null)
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
    );
    return ClipRect(
      key: const ValueKey<String>('nowPlayingCoverFirstBand'),
      child: topInset > 0
          ? Column(
              children: <Widget>[
                SizedBox(
                  key: const ValueKey<String>('nowPlayingStatusStrip'),
                  height: topInset,
                  width: double.infinity,
                  child: strip,
                ),
                Expanded(
                  child: KeyedSubtree(
                    key: const ValueKey<String>('nowPlayingCoverFirstContent'),
                    child: content,
                  ),
                ),
              ],
            )
          : content,
    );
  }
}

/// The Push Status Bar Down strip: the cover's top row darkened toward black,
/// the theme surface until the cover is sampled.
class _StatusBarStrip extends ConsumerWidget {
  const new({required this.coverArtId, required this.revision});

  final String? coverArtId;
  final int revision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colour = nowPlayingStatusStripColour(
      _watchCoverField(ref, coverArtId, revision),
      theme.colorScheme.surface,
    );
    // The app-wide style follows the theme; the strip follows its own colour.
    final dark =
        ThemeData.estimateBrightnessForColor(colour) == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: navisSystemBarStyle(dark ? Brightness.dark : Brightness.light),
      child: ColoredBox(color: colour),
    );
  }
}

CoverColourField? _watchCoverField(WidgetRef ref, String? id, int revision) {
  final trimmed = id?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return ref
          .watch(backgroundCoverColourFieldProvider((trimmed, revision)))
          .value ??
      peekCoverColourField(trimmed);
}

/// Full Cover (#1380): [child], the cover, as a [side] square card with
/// [kFullCoverRadius] corners and the Card Effect behind it, centred between
/// [topReserve] and the title ([band] height less [overlap]).
class _FullCoverCard extends ConsumerWidget {
  const new({
    required this.band,
    required this.side,
    required this.topReserve,
    required this.overlap,
    required this.effect,
    required this.coverArtId,
    required this.revision,
    required this.child,
  });

  final Size band;
  final double side;
  final double topReserve;
  final double overlap;
  final NowPlayingCardEffect effect;
  final String? coverArtId;
  final int revision;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = band.height - overlap - topReserve;
    final top = topReserve + (room - side) / 2;
    final glow = effect == NowPlayingCardEffect.glow
        ? _watchCoverField(ref, coverArtId, revision)?.average
        : null;
    // Glow needs a sampled cover colour; without one it is the Shadow.
    final shadow = NavisColorStyleData.of(context)
        .shadows(FlatArea.nowPlaying, <BoxShadow>[
          glow != null
              ? BoxShadow(
                  color: glow.withValues(
                    alpha: nowPlayingGlowAlpha(glow.computeLuminance()),
                  ),
                  blurRadius: nowPlayingGlowBlur((room - side) / 2),
                )
              : const BoxShadow(
                  color: Color.fromARGB(0x59, 0, 0, 0),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
        ]);
    return SizedBox.fromSize(
      size: band,
      child: Stack(
        children: <Widget>[
          Positioned(
            top: top,
            left: (band.width - side) / 2,
            width: side,
            height: side,
            child: DecoratedBox(
              key: const ValueKey<String>('nowPlayingFullCoverCard'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(kFullCoverRadius),
                boxShadow: shadow,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(kFullCoverRadius),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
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
