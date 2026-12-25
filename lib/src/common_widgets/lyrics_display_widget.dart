import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/player/data/lyrics_resolver.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:navis/src/theme/caption_tint.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_corner_style.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

enum LyricsDisplayMode { synced, unsynced, none }

/// The start of the synced line active at [position], or -1 ms before the
/// first line (and for unsynced lyrics).
///
/// Callers pass this instead of the raw playback position so that
/// [LyricsDisplayWidget] is rebuilt when the active line changes, not on every
/// 5-10 Hz position tick.
Duration lyricsActiveLinePosition(LyricsList? lyrics, Duration position) {
  const beforeFirstLine = Duration(milliseconds: -1);
  final lines = lyrics?.structuredLyrics.firstOrNull?.line;
  if (lines == null || lines.isEmpty) return beforeFirstLine;
  final positionMs = position.inMilliseconds;
  // Lines are ordered by start time; find the last one that has started.
  var low = 0;
  var high = lines.length - 1;
  int? active;
  while (low <= high) {
    final middle = (low + high) >> 1;
    final start = lines[middle].start ?? 0;
    if (start <= positionMs) {
      active = middle;
      low = middle + 1;
    } else {
      high = middle - 1;
    }
  }
  if (active == null) return beforeFirstLine;
  return Duration(milliseconds: lines[active].start ?? 0);
}

/// Whether [lyrics] have timed lines (the first structured set, as the
/// display widget reads it).
bool lyricsAreSynced(LyricsList? lyrics) =>
    lyrics?.structuredLyrics.firstOrNull?.line.any(
      (line) => line.start != null,
    ) ??
    false;

/// The synced line active at [position], or null before the first line and
/// for unsynced or missing lyrics. Built on [lyricsActiveLinePosition], so it
/// picks the same line as the display widget.
LyricLine? lyricsActiveLine(LyricsList? lyrics, Duration position) {
  if (!lyricsAreSynced(lyrics)) return null;
  final start = lyricsActiveLinePosition(lyrics, position);
  if (start.isNegative) return null;
  return lyrics!.structuredLyrics.first.line.firstWhere(
    (line) => (line.start ?? 0) == start.inMilliseconds,
  );
}

/// Contrast the active line and the other lines keep over the Artwork
/// background (LY2): AA for text, and AA for large text for the faded rest.
const double lyricsActiveMinContrast = kCaptionMinContrast;
const double lyricsInactiveMinContrast = 3.0;

/// The share of the lyrics pane that fades out at each end (LY1: one rule on
/// every surface).
const double lyricsFadeShare = 0.17;

/// The desktop stage's pane is tall (about 880 px at 1920x1080), so its fade
/// stops at this many px rather than eating three or four lines per end.
const double lyricsStageFadeMaxPx = 96;

/// The alpha mask of a lyrics pane: clear at both ends, opaque in between.
/// [maxFadePx] caps the fade length on tall panes (the stage).
LinearGradient lyricsFadeGradient(double height, {double? maxFadePx}) {
  var edge = height > 48 ? lyricsFadeShare : 0.0;
  if (edge > 0 && maxFadePx != null) edge = math.min(edge, maxFadePx / height);
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: const [
      Colors.transparent,
      Colors.black,
      Colors.black,
      Colors.transparent,
    ],
    stops: [0, edge, 1 - edge, 1],
  );
}

/// The desktop stage's lyrics look (N5c): bigger start-aligned lines, the
/// current one bold in the text colour, the rest falling off in alpha over
/// five lines. Absent, the widget keeps its N3 look everywhere else.
class LyricsStageStyle {
  const new({
    required this.currentSize,
    required this.currentHeight,
    required this.lineSize,
    required this.lineHeight,
    required this.gap,
    required this.maxWidth,
    required this.followAlignment,
    this.pastAlpha = (0.5, 0.14),
    this.futureAlpha = (0.36, 0.10),
  });

  /// Font size and line height (px) of the current line and of the others.
  final double currentSize, currentHeight, lineSize, lineHeight;

  /// Vertical space between lines, [maxWidth] the widest a line gets.
  final double gap, maxWidth;

  /// Where the current line rests, as a fraction of the pane height.
  final double followAlignment;

  /// Alpha of the line 1 and of the line 5 away from the current one.
  final (double, double) pastAlpha, futureAlpha;

  /// Ink alpha [distance] lines away: [alphas].$1 at 1, .$2 from 5 on.
  static double alphaAt((double, double) alphas, int distance) {
    final t = (distance.clamp(1, 5) - 1) / 4;
    return alphas.$1 + (alphas.$2 - alphas.$1) * t;
  }
}

class LyricsDisplayWidget extends StatefulWidget {
  const new({
    required this.lyrics,
    required this.currentPosition,
    this.onSeek,
    this.sourceLabel,
    this.attribution,
    this.instrumental = false,
    this.stageStyle,
    this.fadeEdges = false,
    this.scrubbing = false,
    super.key,
  });

  final LyricsList lyrics;
  final Duration currentPosition;
  final void Function(Duration position)? onSeek;
  final String? sourceLabel;
  final String? attribution;
  final bool instrumental;

  /// The desktop stage's look; null keeps the N3 look.
  final LyricsStageStyle? stageStyle;

  /// Fade the top and bottom [lyricsFadeShare] of the pane (the stage look
  /// always does), so a scrolling list does not cut its edge lines hard.
  final bool fadeEdges;

  /// [currentPosition] is a seek drag's target: follow it over any manual
  /// scroll, jumping so a fast drag never queues animations.
  final bool scrubbing;

  @override
  State<LyricsDisplayWidget> createState() => _LyricsDisplayWidgetState();
}

class _LyricsDisplayWidgetState extends State<LyricsDisplayWidget> {
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();

  int? _currentLineIndex;
  bool _autoScroll = true;
  bool _manualScrollActive = false;
  bool _panZoomActive = false;
  bool _followAnimationActive = false;
  int _scrollRevision = 0;

  /// The synced pane's height from its last layout (0 before the first).
  double _paneHeight = 0;
  Timer? _autoScrollReengageTimer;

  /// Where the active line rests: this fraction of the viewport height down.
  double get _followAlignment => widget.stageStyle?.followAlignment ?? 0.4;

  /// Grace period before auto-scroll re-engages after a user interaction.
  static const _autoScrollReengageDelay = Duration(milliseconds: 2500);

  @override
  void initState() {
    super.initState();
    _updateCurrentLine(animate: false);
  }

  @override
  void didUpdateWidget(LyricsDisplayWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lyrics != oldWidget.lyrics) {
      _pauseFollowing();
      _autoScroll = true;
      _manualScrollActive = _panZoomActive = false;
      _currentLineIndex = null;
    }
    final scrubStarted = widget.scrubbing && !oldWidget.scrubbing;
    if (widget.scrubbing != oldWidget.scrubbing) {
      // A gesture that overlapped the drag must not leave the hold stuck on.
      _manualScrollActive = _panZoomActive = false;
    }
    if (scrubStarted) {
      _autoScrollReengageTimer?.cancel();
      _autoScroll = true;
      // No line matches this, so the current one is scrolled to again.
      _currentLineIndex = -1;
    }
    if (scrubStarted ||
        widget.currentPosition != oldWidget.currentPosition ||
        widget.lyrics != oldWidget.lyrics) {
      _updateCurrentLine(animate: !widget.scrubbing);
    }
    if (widget.stageStyle?.followAlignment !=
        oldWidget.stageStyle?.followAlignment) {
      _refollowAfterLayout();
    }
  }

  /// Puts the current line back at its resting spot once the new padding or
  /// pane height has laid out (a resize or style change moves it otherwise).
  void _refollowAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final line = _currentLineIndex;
      if (mounted && _autoScroll && line != null) {
        _scrollToLine(line, animate: false);
      }
    });
  }

  @override
  void dispose() {
    _autoScrollReengageTimer?.cancel();
    super.dispose();
  }

  void _updateCurrentLine({required bool animate}) {
    if (!_hasSyncedLyrics) return;

    final structuredLyrics = widget.lyrics.structuredLyrics.firstOrNull;
    if (structuredLyrics == null) return;

    final lines = structuredLyrics.line;
    final positionMs = widget.currentPosition.inMilliseconds;

    int? newIndex;
    for (var i = 0; i < lines.length; i++) {
      final lineStart = lines[i].start ?? 0;
      if (positionMs >= lineStart) {
        newIndex = i;
      } else {
        break;
      }
    }

    if (newIndex != _currentLineIndex) {
      final from = _currentLineIndex;
      setState(() {
        _currentLineIndex = newIndex;
      });
      // Only scroll when the active line actually changes, not on every tick.
      // Dragging back before the first line returns to the top.
      if (_autoScroll && (newIndex != null || widget.scrubbing)) {
        _scrollToLine(newIndex ?? 0, animate: animate, from: from);
      }
    }
  }

  void _scrollToLine(int index, {required bool animate, int? from}) {
    final revision = ++_scrollRevision;
    if (!_itemScrollController.isAttached) {
      // Controller not yet attached — retry after the first frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _autoScroll &&
            revision == _scrollRevision &&
            (_currentLineIndex ?? 0) == index &&
            _itemScrollController.isAttached) {
          _scrollToLine(index, animate: false);
        }
      });
      return;
    }

    // In the stage look the line that just stopped being current shrinks
    // while the scroll runs. Above the target, that pulls the target up by
    // the difference, so aim that much lower.
    var alignment = _followAlignment;
    final stage = widget.stageStyle;
    final paneHeight = _paneHeight;
    if (stage != null && from != null && from < index && paneHeight > 0) {
      alignment += (stage.currentHeight - stage.lineHeight) / paneHeight;
    }

    if (animate && !MotionPolicy.of(context).reduceMotion) {
      _followAnimationActive = true;
      unawaited(
        _itemScrollController
            .scrollTo(
              index: index,
              alignment: alignment,
              duration: const Duration(milliseconds: 300),
              curve: Easing.standard,
            )
            .whenComplete(() {
              if (revision == _scrollRevision) _followAnimationActive = false;
            }),
      );
    } else {
      _itemScrollController.jumpTo(index: index, alignment: _followAlignment);
    }
  }

  void _pauseFollowing({bool stopAnimation = true}) {
    if (widget.scrubbing) return;
    _autoScrollReengageTimer?.cancel();
    _scrollRevision++;
    if (stopAnimation &&
        _followAnimationActive &&
        _itemScrollController.isAttached) {
      // Jump to the same visible item's alignment to stop an outstanding
      // automatic animation without pulling the reader back to the song.
      final visible = _itemPositionsListener.itemPositions.value
          .where(
            (item) => item.itemLeadingEdge >= 0 && item.itemLeadingEdge < 1,
          )
          .firstOrNull;
      if (visible != null) {
        _itemScrollController.jumpTo(
          index: visible.index,
          alignment: visible.itemLeadingEdge,
        );
      }
    }
    _followAnimationActive = false;
    if (_autoScroll) setState(() => _autoScroll = false);
  }

  void _startAutoScrollReengageTimer() {
    _autoScrollReengageTimer?.cancel();
    _autoScrollReengageTimer = Timer(_autoScrollReengageDelay, () {
      if (!mounted || _manualScrollActive) return;
      setState(() {
        _autoScroll = true;
      });
      if (_currentLineIndex != null) {
        _scrollToLine(_currentLineIndex!, animate: true);
      }
    });
  }

  bool get _hasSyncedLyrics {
    return lyricsAreSynced(widget.lyrics);
  }

  bool get _hasUnsyncedLyrics {
    return plainLyricsText(widget.lyrics).trim().isNotEmpty;
  }

  LyricsDisplayMode get _displayMode {
    if (_hasSyncedLyrics) return LyricsDisplayMode.synced;
    if (_hasUnsyncedLyrics) return LyricsDisplayMode.unsynced;
    return LyricsDisplayMode.none;
  }

  @override
  Widget build(BuildContext context) {
    return switch (_displayMode) {
      LyricsDisplayMode.synced => _buildSyncedLyrics(context),
      LyricsDisplayMode.unsynced => _buildUnsyncedLyrics(context),
      LyricsDisplayMode.none => _buildNoLyrics(context),
    };
  }

  Widget _buildSyncedLyrics(BuildContext context) {
    final structuredLyrics = widget.lyrics.structuredLyrics.first;
    final lines = structuredLyrics.line;
    final hasFooter = _hasFooter;

    return LayoutBuilder(
      builder: (context, constraints) {
        assert(
          constraints.hasBoundedHeight,
          'The follow padding is a fraction of the pane height, so '
          'LyricsDisplayWidget needs a bounded height.',
        );
        final inactiveFontSize = _resolveSyncedFontSize(constraints.maxWidth);
        final activeFontSize = inactiveFontSize + 2;
        final horizontalPadding = (constraints.maxWidth * 0.06).clamp(
          20.0,
          48.0,
        );
        final verticalPadding = (inactiveFontSize * 0.65).clamp(10.0, 20.0);
        final followAlignment = _followAlignment;
        if (_paneHeight > 0 && _paneHeight != constraints.maxHeight) {
          _refollowAfterLayout();
        }
        _paneHeight = constraints.maxHeight;

        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollStartNotification &&
                notification.dragDetails != null) {
              _manualScrollActive = true;
              // A touch drag already replaced the automatic scroll activity.
              _pauseFollowing(stopAnimation: false);
            } else if (notification is ScrollEndNotification &&
                !_autoScroll &&
                !_panZoomActive) {
              _manualScrollActive = false;
              _startAutoScrollReengageTimer();
            }
            return false;
          },
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                _pauseFollowing();
                if (!_manualScrollActive) _startAutoScrollReengageTimer();
              }
            },
            onPointerPanZoomStart: (_) {
              _manualScrollActive = _panZoomActive = true;
              _pauseFollowing();
            },
            onPointerPanZoomUpdate: (_) => _pauseFollowing(),
            onPointerPanZoomEnd: (_) {
              _manualScrollActive = _panZoomActive = false;
              _startAutoScrollReengageTimer();
            },
            child: Stack(
              children: [
                _stageFade(
                  ScrollablePositionedList.builder(
                    itemScrollController: _itemScrollController,
                    itemPositionsListener: _itemPositionsListener,
                    // The top padding lets even the first line scroll down to the
                    // resting height; with less, the list is clamped at the top
                    // and the active line walks down the screen for the first
                    // lines, then slides back up once scrolling is possible.
                    // The matching bottom padding lets the last lines reach the
                    // same height; a fixed 100 left short lyrics and the end of a
                    // song resting 77-85% down.
                    padding: EdgeInsets.only(
                      top: constraints.maxHeight * followAlignment,
                      bottom: constraints.maxHeight * (1 - followAlignment),
                    ),
                    itemCount: lines.length + (hasFooter ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (hasFooter && index == lines.length) {
                        return _buildFooter(context);
                      }
                      final line = lines[index];
                      final colors = Theme.of(context).colorScheme;
                      final stage = widget.stageStyle;
                      if (stage != null) {
                        return _buildStageLine(context, stage, line, index);
                      }
                      // Same size and weight on every line, so the active line
                      // changes ink only and nothing reflows.
                      final isCurrent = index == _currentLineIndex;
                      final ink = isCurrent
                          ? _readable(
                              context,
                              NowPlayingArtworkLayerScope.accentOf(context),
                              lyricsActiveMinContrast,
                            )
                          : _readable(
                              context,
                              colors.onSurface.withValues(
                                alpha: index < (_currentLineIndex ?? -1)
                                    ? 0.5
                                    : 0.62,
                              ),
                              lyricsInactiveMinContrast,
                            );

                      return InkWell(
                        onTap: widget.onSeek != null && line.start != null
                            ? () => widget.onSeek!(
                                Duration(milliseconds: line.start!),
                              )
                            : null,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: horizontalPadding,
                            vertical: verticalPadding,
                          ),
                          child: _readingColumn(
                            AnimatedDefaultTextStyle(
                              duration: MotionPolicy.of(context).lyricLine,
                              curve: Easing.standard,
                              style: Theme.of(context).textTheme.titleMedium!
                                  .copyWith(
                                    color: ink,
                                    fontWeight: FontWeight.w600,
                                    fontSize: activeFontSize,
                                  ),
                              child: Text(
                                line.value ?? '',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (!_autoScroll)
                  Positioned(
                    bottom: 16,
                    right: 16,
                    child: FloatingActionButton.small(
                      // A circle in Pill like every FAB; Soft and Square scale
                      // Material's small FAB corner (12 px), as the themed FAB
                      // shape is the regular, larger one.
                      shape:
                          NavisShapeData.of(context).style ==
                              NavisCornerStyle.rounded
                          ? const StadiumBorder()
                          : RoundedRectangleBorder(
                              borderRadius: NavisShapeData.of(context)
                                  .scaledAll(12),
                            ),
                      onPressed: () {
                        _autoScrollReengageTimer?.cancel();
                        setState(() => _autoScroll = true);
                        if (_currentLineIndex != null) {
                          _scrollToLine(_currentLineIndex!, animate: true);
                        }
                      },
                      child: const Icon(Icons.my_location),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildUnsyncedLyrics(BuildContext context) {
    final unsyncedLyrics = plainLyricsText(widget.lyrics);
    final hasFooter = _hasFooter;

    final stage = widget.stageStyle;
    if (stage != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: stage.maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  unsyncedLyrics,
                  textAlign: TextAlign.start,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontSize: stage.lineSize,
                    height: stage.lineHeight / stage.lineSize,
                    color: _readable(
                      context,
                      Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: 0.72),
                      lyricsActiveMinContrast,
                    ),
                  ),
                ),
                if (hasFooter) ...<Widget>[
                  const SizedBox(height: 20),
                  _buildFooter(context),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final fontSize = _resolveUnsyncedFontSize(constraints.maxWidth);
        final horizontalPadding = (constraints.maxWidth * 0.06).clamp(
          20.0,
          56.0,
        );
        // The first and last lines rest clear of the fade.
        final edge = widget.fadeEdges
            ? math.max(24.0, constraints.maxHeight * lyricsFadeShare)
            : 24.0;
        return _stageFade(
          SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              edge,
              horizontalPadding,
              edge,
            ),
            child: _readingColumn(
              Column(
                children: <Widget>[
                  Text(
                    unsyncedLyrics,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      height: 1.8,
                      fontSize: fontSize,
                      color: _readable(
                        context,
                        Theme.of(context).colorScheme.onSurface,
                        lyricsActiveMinContrast,
                      ),
                    ),
                  ),
                  if (hasFooter) ...<Widget>[
                    const SizedBox(height: 20),
                    _buildFooter(context),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// One synced line in the stage look: the current line grows and goes bold
  /// (the list reflows, accepted in this style only), the rest fade with the
  /// distance from it.
  Widget _buildStageLine(
    BuildContext context,
    LyricsStageStyle stage,
    LyricLine line,
    int index,
  ) {
    final colors = Theme.of(context).colorScheme;
    final current = _currentLineIndex ?? -1;
    final isCurrent = index == current;
    final alpha = isCurrent
        ? 1.0
        : LyricsStageStyle.alphaAt(
            index < current ? stage.pastAlpha : stage.futureAlpha,
            (index - current).abs(),
          );
    final size = isCurrent ? stage.currentSize : stage.lineSize;
    final height = isCurrent ? stage.currentHeight : stage.lineHeight;
    return InkWell(
      onTap: widget.onSeek != null && line.start != null
          ? () => widget.onSeek!(Duration(milliseconds: line.start!))
          : null,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: stage.gap / 2),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: stage.maxWidth),
            child: AnimatedDefaultTextStyle(
              duration: MotionPolicy.of(context).lyricLine,
              curve: Easing.standard,
              style: Theme.of(context).textTheme.titleMedium!.copyWith(
                color: _readable(
                  context,
                  colors.onSurface.withValues(alpha: alpha),
                  isCurrent
                      ? lyricsActiveMinContrast
                      : lyricsInactiveMinContrast,
                ),
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                fontSize: size,
                height: height / size,
              ),
              child: Text(line.value ?? '', textAlign: TextAlign.start),
            ),
          ),
        ),
      ),
    );
  }

  /// Fades the pane's top and bottom [lyricsFadeShare] (alpha mask, not an
  /// overlay) in the stage look and when [LyricsDisplayWidget.fadeEdges] is
  /// set (the stage's fade is capped at [lyricsStageFadeMaxPx]); other panes
  /// stay unmasked.
  Widget _stageFade(Widget list) {
    if (widget.stageStyle == null && !widget.fadeEdges) return list;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => lyricsFadeGradient(
        rect.height,
        maxFadePx: widget.stageStyle == null ? null : lyricsStageFadeMaxPx,
      ).createShader(rect),
      child: list,
    );
  }

  /// [wanted] ink, moved toward the theme's on-surface (or white/black) just
  /// far enough to reach [minContrast] over the veiled Artwork cover behind
  /// the lyrics (LY2). Off the Artwork background it is [wanted] unchanged.
  Color _readable(BuildContext context, Color wanted, double minContrast) {
    final backdrop = NowPlayingArtworkLayerScope.backdropOf(context);
    if (backdrop == null) return wanted;
    return inkWithContrast(
      wanted,
      Theme.of(context).colorScheme.onSurface,
      backdrop,
      minContrast,
    );
  }

  /// Caps a block of lyric text at the reading width, centred; narrower panes
  /// are unchanged. The scroll area and tap target stay full width.
  Widget _readingColumn(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: ContentLayout.readingWidth),
      child: child,
    ),
  );

  double _resolveSyncedFontSize(double width) {
    if (width >= 1500) return 30;
    if (width >= 1200) return 27;
    if (width >= 980) return 24;
    if (width >= 760) return 21;
    if (width >= 560) return 18;
    return 16;
  }

  double _resolveUnsyncedFontSize(double width) {
    final synced = _resolveSyncedFontSize(width);
    return (synced - 2).clamp(15.0, 28.0);
  }

  bool get _hasFooter {
    final source = widget.sourceLabel;
    final attribution = widget.attribution;
    return (source != null && source.trim().isNotEmpty) ||
        (attribution != null && attribution.trim().isNotEmpty);
  }

  Widget _buildFooter(BuildContext context) {
    final source = widget.sourceLabel;
    final attribution = widget.attribution;
    // The stage look keeps one left edge: the labels start-align with the lines.
    final stage = widget.stageStyle;
    final align = stage == null ? TextAlign.center : TextAlign.start;
    final labels = Column(
      crossAxisAlignment: stage == null
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: <Widget>[
        if (source != null && source.trim().isNotEmpty)
          Text(
            source,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: _readable(
                context,
                Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: 0.85),
                lyricsInactiveMinContrast,
              ),
            ),
            textAlign: align,
          ),
        if (attribution != null && attribution.trim().isNotEmpty)
          Text(
            attribution,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: _readable(
                context,
                Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: 0.75),
                lyricsInactiveMinContrast,
              ),
            ),
            textAlign: align,
          ),
      ],
    );
    if (stage != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 12),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: stage.maxWidth),
            child: labels,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: _readingColumn(labels),
    );
  }

  Widget _buildNoLyrics(BuildContext context) {
    // Scales down in a small cover box (Up Next peek, short phones).
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 64,
              color: _readable(
                context,
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.3),
                lyricsInactiveMinContrast,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              widget.instrumental
                  ? AppLocalizations.of(context)!.lyricsInstrumental
                  : AppLocalizations.of(context)!.lyricsNoneAvailable,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: _readable(
                  context,
                  Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.6),
                  lyricsActiveMinContrast,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
