import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart'
    show trackRowReservedHeight;
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_title_block.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider, songByIdProvider;
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:audio_service/audio_service.dart' show AudioServiceRepeatMode;

/// The next [count] queue indexes after [current] (Cover with What's Next).
///
/// Wraps past the end only when [repeatAll]; never repeats an index and never
/// includes [current]. A null or out-of-range [current] has no upcoming rows.
List<int> nowPlayingUpNextIndexes({
  required int length,
  required int? current,
  required bool repeatAll,
  required int count,
}) {
  if (current == null || current < 0 || current >= length) return const [];
  final out = <int>[];
  for (var i = current + 1; i < length && out.length < count; i++) {
    out.add(i);
  }
  if (repeatAll) {
    for (var i = 0; i < current && out.length < count; i++) {
      out.add(i);
    }
  }
  return out;
}

/// The panel's start content edge: header title and row cover art.
const double nowPlayingUpNextStartGutter = 24;

/// The header's end padding, outside the Queue button.
const double nowPlayingUpNextHeaderEnd = 12;

/// The rows' end inset: their duration ends where the header's chevron icon
/// ends: [nowPlayingUpNextHeaderEnd] plus the Queue button's 16 dp own inset
/// (Material's default button padding at text scale 1; it shrinks as the text
/// scale grows, so the duration then sits a few dp inside the chevron).
const double nowPlayingUpNextEndGutter = nowPlayingUpNextHeaderEnd + 16;

/// Height of one peek row: a song row, or with [compact] (the phone peek) a
/// 56 dp row of one title line, so two rows fit under the cover with insets.
double nowPlayingUpNextRowHeight(
  BuildContext context, {
  bool compact = false,
}) => trackRowReservedHeight(
  context,
  padding: NavisDensityScope.of(context).trackRowPadding,
  titleLines: compact ? 1 : 2,
  minHeight: compact ? 56 : null,
);

/// Height of the peek for [rows] rows: top pad, header, rows, bottom pad.
double nowPlayingUpNextPeekHeight(
  BuildContext context,
  int rows, {
  bool compact = false,
}) => 12 + 48 + rows * nowPlayingUpNextRowHeight(context, compact: compact) + 8;

/// The gap between the action row and the phone peek's top.
const double nowPlayingUpNextRowGap = 14;

/// How many rows the phone peek gets and the layout that leaves room for it.
///
/// [layout] is computed at the full body height ([bodyHeight]; so the tier and
/// the album line do not change). The peek and the [nowPlayingUpNextRowGap]
/// above it are paid from the slack first (every gap down to its minimum, the
/// cover-side gaps first) and only then from the cover, so a normal phone
/// rests on a large cover. Rows drop 2, 1, 0 while the cover would fall under
/// [NowPlayingPhoneLayout.artFloorMin]; a body under 700 dp, or one that
/// already scales its upper part, gets the header-only peek (it still opens
/// the queue) and drops the info line.
({int rows, NowPlayingPhoneLayout layout}) nowPlayingUpNextPhoneFit(
  BuildContext context,
  NowPlayingPhoneLayout layout, {
  required double bodyHeight,
}) {
  if (!layout.scalesUpper && bodyHeight >= 700) {
    for (final n in const <int>[2, 1]) {
      final fit = _slackFirst(
        layout,
        nowPlayingUpNextPeekHeight(context, n, compact: true) +
            nowPlayingUpNextRowGap -
            layout.bottom,
      );
      if (fit.art >= NowPlayingPhoneLayout.artFloorMin) {
        return (rows: n, layout: _withArt(layout, fit));
      }
    }
  }
  return (
    rows: 0,
    layout: _withArt(
      layout,
      _slackFirst(
        layout,
        nowPlayingUpNextPeekHeight(context, 0, compact: true) +
            nowPlayingUpNextRowGap -
            layout.bottom -
            layout.infoBlock -
            layout.afterInfo,
        dropInfo: true,
      ),
      headerOnly: true,
    ),
  );
}

/// NPW1 P3a: where the What's Next sheet rests at its half stop: [top] is the
/// sheet's top, [rows] the upcoming rows it shows (the last one touches the
/// bottom), [slack] the room the half header block shares between its gaps.
typedef NowPlayingUpNextHalf = ({double top, int rows, double slack});

/// The rows that fill [visibleHeight] of the sheet panel (its header and
/// padding, then rows): the Up Next peek grows by this while a drag reveals
/// more of the queue. At least [min]; at most [cap] rows.
///
/// ponytail: 10 rows cap, raise it if phones get taller (a 6" body fits ~9).
int nowPlayingQueueRevealRows(
  BuildContext context, {
  required double visibleHeight,
  int min = 0,
  int cap = 10,
}) {
  final chrome = nowPlayingUpNextPeekHeight(context, 0, compact: true);
  final rowHeight = nowPlayingUpNextRowHeight(context, compact: true);
  // The epsilon keeps a stop that ends exactly on a row from adding another.
  final fit = ((visibleHeight - chrome) / rowHeight - 1e-6).ceil();
  return math.max(min, math.min(cap, fit));
}

/// The peek stop of a sheet that rests hidden: the largest of 3, 2 or 1 rows
/// whose panel takes at most half of the body. `top` is the sheet's top
/// there (pass it as `halfTop`, with `halfRows: rows`, and no half block).
NowPlayingUpNextHalf nowPlayingPeekStopFit(
  BuildContext context, {
  required double bodyHeight,
}) {
  var rows = 3;
  while (rows > 1 &&
      nowPlayingUpNextPeekHeight(context, rows, compact: true) >
          bodyHeight / 2) {
    rows--;
  }
  return (
    top: bodyHeight - nowPlayingUpNextPeekHeight(context, rows, compact: true),
    rows: rows,
    slack: 0,
  );
}

/// The half header: a 120 dp cover with the title and a quiet transport
/// beside it, then the seek bar and the action row (C-half).
const double nowPlayingHalfArt = 120;

/// The quiet transport under the half header's title, and the room the title
/// block has above it.
const double nowPlayingHalfTransport = 48;
const double nowPlayingHalfTitleRoom =
    nowPlayingHalfArt - nowPlayingHalfTransport;

/// The height the half header needs before any slack: top pad, cover, gap,
/// seek bar, gap, action row, gap under it.
double nowPlayingHalfBlockHeight(NowPlayingPhoneLayout layout) =>
    16 +
    nowPlayingHalfArt +
    12 +
    layout.seekBlock +
    8 +
    layout.actionBlock +
    14;

/// The half stop, or null when it is not offered: the body under 700 dp, a
/// header that does not fit (the right column under three 48 dp buttons, or
/// the two-line title block, title and artist, taller than
/// [nowPlayingHalfTitleRoom] at this text scale),
/// or no room for more rows than the peek. Whether there are two upcoming
/// songs is the sheet's to say (it watches the queue).
NowPlayingUpNextHalf? nowPlayingUpNextHalfFit(
  BuildContext context,
  NowPlayingPhoneLayout layout, {
  required double width,
  required double bodyHeight,
  required int peekRows,
  bool externalSource = false,
}) {
  if (bodyHeight < 700 || layout.seekBlock == 0) return null;
  const margin = NowPlayingPhoneLayout.contentMargin;
  if (width - 2 * margin - nowPlayingHalfArt - 16 < 3 * 48) return null;
  // The title block over the transport must fit the cover's height, or its
  // last line would clip; a remote-source line never fits.
  if (externalSource ||
      NowPlayingTitleBlock.halfHeight(context) > nowPlayingHalfTitleRoom) {
    return null;
  }
  final block = nowPlayingHalfBlockHeight(layout);
  final rowHeight = nowPlayingUpNextRowHeight(context, compact: true);
  const chrome = 12 + 48 + 8;
  final rows =
      ((bodyHeight - math.max(block, bodyHeight * 0.5) - chrome) / rowHeight)
          .floor();
  if (rows < 3 || rows <= peekRows) return null;
  final top = bodyHeight - chrome - rows * rowHeight;
  return (top: top, rows: rows, slack: math.max(0, top - block));
}

/// [layout]'s gaps and cover after taking [need] dp, in this order: the
/// slack that sat above and under the cover, then the control gaps down to
/// their range minima, then the cover. The cover-side gaps keep their regular
/// size, so the cover never sits tight against the top. A negative [need]
/// leaves the cover as it was (the room gathers above it). With [dropInfo]
/// the info gap is not cut: the caller already credits it in [need].
({
  double art,
  double aboveArt,
  double artToTitle,
  double afterTitle,
  double afterInfo,
  double afterSeek,
  double afterTransport,
})
_slackFirst(
  NowPlayingPhoneLayout layout,
  double need, {
  bool dropInfo = false,
}) {
  var left = need;
  double take(double gap, double min) {
    if (left <= 0) return gap;
    final cut = math.min(left, math.max<double>(0, gap - min));
    left -= cut;
    return gap - cut;
  }

  final fromSlack = math.max<double>(0, math.min(left, layout.slack));
  left -= fromSlack;
  final aboveArt =
      layout.aboveArt - fromSlack * NowPlayingPhoneLayout.slackAboveArtShare;
  final artToTitle =
      layout.artToTitle -
      fromSlack * (1 - NowPlayingPhoneLayout.slackAboveArtShare);
  final afterTitle = take(
    layout.afterTitle,
    NowPlayingPhoneLayout.afterTitleRange.$1,
  );
  final afterInfo = dropInfo
      ? layout.afterInfo
      : take(
          layout.afterInfo,
          layout.showInfo ? NowPlayingPhoneLayout.afterInfoRange.$1 : 0,
        );
  final afterSeek = take(
    layout.afterSeek,
    NowPlayingPhoneLayout.afterSeekRange.$1,
  );
  final afterTransport = take(
    layout.afterTransport,
    NowPlayingPhoneLayout.afterTransportRange.$1,
  );
  return (
    art: math.min(layout.artSize, layout.artSize - left),
    aboveArt: aboveArt,
    artToTitle: artToTitle,
    afterTitle: afterTitle,
    afterInfo: afterInfo,
    afterSeek: afterSeek,
    afterTransport: afterTransport,
  );
}

NowPlayingPhoneLayout _withArt(
  NowPlayingPhoneLayout l,
  ({
    double art,
    double aboveArt,
    double artToTitle,
    double afterTitle,
    double afterInfo,
    double afterSeek,
    double afterTransport,
  })
  fit, {
  bool headerOnly = false,
}) => NowPlayingPhoneLayout(
  tier: l.tier,
  artSize: fit.art,
  artMargin: l.artMargin,
  t: l.t,
  slack: l.slack,
  scalesUpper: l.scalesUpper,
  showInfo: l.showInfo && !headerOnly,
  foldAlbum: l.foldAlbum,
  largeTransport: l.largeTransport,
  titleSize: l.titleSize,
  artistSize: l.artistSize,
  albumSize: l.albumSize,
  titleGap: l.titleGap,
  albumGap: l.albumGap,
  titleBlock: l.titleBlock,
  infoBlock: headerOnly ? 0 : l.infoBlock,
  seekBlock: l.seekBlock,
  transportBlock: l.transportBlock,
  actionBlock: l.actionBlock,
  aboveArt: fit.aboveArt,
  artToTitle: fit.artToTitle,
  afterTitle: fit.afterTitle,
  afterInfo: headerOnly ? 0 : fit.afterInfo,
  afterSeek: fit.afterSeek,
  afterTransport: fit.afterTransport,
  bottom: nowPlayingUpNextRowGap,
);

/// The Up Next panel under the Now Playing controls: a header with a Queue
/// button and [rows] tappable upcoming songs. It keeps its height whatever the
/// queue holds, so the layout never jumps at the end of the queue.
///
/// A swipe up anywhere on it calls [onOpenQueue]: the expandable sheet's own
/// queue swipe ignores its bottom guard zone, where this panel sits. A
/// [Listener] takes no part in the gesture arena, so swipe-down to collapse
/// and row taps are unaffected.
class NowPlayingUpNextPeek extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.rows,
    required this.onOpenQueue,
    this.bottomBleed = 0,
    this.swipeOpens = true,
    this.reserveRows,
    this.compactRows = false,
    this.castStatus = false,
  });

  final int rows;

  /// A sheet that covers the controls (Classic's hidden-rest peek) keeps the
  /// cast status visible: "Playing on {device}" beside the title while casting.
  final bool castStatus;

  /// The phone's compact rows (see [nowPlayingUpNextRowHeight]).
  final bool compactRows;

  /// Rows of height kept when the queue holds fewer songs than [rows]; null
  /// keeps all [rows] (the phone, so the layout never jumps at the queue's
  /// end). The tablet's uncapped list keeps only its minimum, so a short
  /// queue leaves no empty panel below its last row.
  final int? reserveRows;
  final VoidCallback onOpenQueue;

  /// The panel paints this far below its box (the bottom safe inset).
  final double bottomBleed;

  /// False when the host already opens the queue on a swipe up (the tablet
  /// column's drag detector), so one fling never opens it twice.
  final bool swipeOpens;

  @override
  ConsumerState<NowPlayingUpNextPeek> createState() =>
      _NowPlayingUpNextPeekState();
}

class _NowPlayingUpNextPeekState extends ConsumerState<NowPlayingUpNextPeek> {
  static const _swipeVelocity = 300.0;
  VelocityTracker? _tracker;

  void _track(PointerEvent e) => _tracker?.addPosition(e.timeStamp, e.position);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final queueIds = ref.watch(queueProvider);
    final playback = ref.watch(playerStateProvider);
    // The playing index, not the centring helper's: that one is null while a
    // queue replacement loads, and the rows must stay (tiles disable taps).
    final playingIndex = queuePlayingIndex(playback, queueIds);
    final actionsDisabled = queueActionsDisabled(playback);
    final castDevice = widget.castStatus
        ? ref.watch(castActiveDeviceNameProvider)
        : null;
    final indexes = nowPlayingUpNextIndexes(
      length: queueIds.length,
      current: playingIndex,
      repeatAll:
          playback.repeatMode == AudioServiceRepeatMode.all ||
          playback.repeatMode == AudioServiceRepeatMode.group,
      count: widget.rows,
    );
    final rowHeight = nowPlayingUpNextRowHeight(
      context,
      compact: widget.compactRows,
    );

    Widget row(int i) => SizedBox(
      key: ValueKey<String>('nowPlayingUpNextRow-$i'),
      height: rowHeight,
      child: ref
          .watch(songByIdProvider(queueIds[i]))
          .when(
            data: (song) {
              if (song == null) return const SizedBox.shrink();
              final duration = song.duration;
              return QueueTrackTile(
                song: song,
                indicatorState: queueRowIndicatorState(
                  playback,
                  queueIds,
                  i,
                  playingIndex,
                ),
                actionsDisabled: actionsDisabled,
                fixedHeight: widget.compactRows ? rowHeight : null,
                contentPadding: const EdgeInsetsDirectional.only(
                  start: nowPlayingUpNextStartGutter,
                  end: nowPlayingUpNextEndGutter,
                ),
                onTap: () => ref.read(queueProvider.notifier).playFromIndex(i),
                trailing: duration == null
                    ? null
                    : Text(
                        formatDuration(Duration(seconds: duration)),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
              );
            },
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
    );

    final panel = Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(
                start: nowPlayingUpNextStartGutter,
                end: nowPlayingUpNextHeaderEnd,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Semantics(
                      header: true,
                      container: true,
                      // The title keeps its natural width (at most 60% of
                      // the row while casting); the cast status takes the rest.
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final title = Text(
                            l10n.nowPlayingUpNextTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          );
                          return Row(
                            children: <Widget>[
                              if (castDevice == null)
                                Flexible(child: title)
                              else ...<Widget>[
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: box.maxWidth * 0.6,
                                  ),
                                  child: title,
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: CastStatusLine(
                                    device: castDevice,
                                    textKey: const ValueKey<String>(
                                      'nowPlayingPeekCastStatus',
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey<String>('nowPlayingUpNextQueueButton'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: widget.onOpenQueue,
                    icon: const Icon(Icons.keyboard_arrow_up),
                    iconAlignment: IconAlignment.end,
                    label: Text(l10n.nowPlayingQueue),
                  ),
                ],
              ),
            ),
          ),
          if (indexes.isEmpty && widget.rows > 0)
            SizedBox(
              height: rowHeight,
              child: Center(
                child: Text(
                  l10n.nowPlayingUpNextEmpty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            for (final i in indexes) row(i),
          // Fewer songs than reserved rows: keep the panel's height.
          SizedBox(
            height:
                ((widget.reserveRows ?? widget.rows) -
                        (indexes.isEmpty ? 1 : indexes.length))
                    .clamp(0, widget.rows) *
                rowHeight,
          ),
        ],
      ),
    );

    final body = Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        // ponytail: paints under the inset locally; lift into the surface
        // if a third layout needs it.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          bottom: -widget.bottomBleed,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(NavisRadius.xl),
              ),
            ),
          ),
        ),
        // Rows ink on this, above the painted background.
        Material(type: MaterialType.transparency, child: panel),
      ],
    );
    if (!widget.swipeOpens) return body;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _tracker = VelocityTracker.withKind(e.kind);
        _track(e);
      },
      onPointerMove: _track,
      onPointerUp: (e) {
        _track(e);
        final dy = _tracker?.getVelocity().pixelsPerSecond.dy ?? 0;
        _tracker = null;
        if (dy < -_swipeVelocity) widget.onOpenQueue();
      },
      onPointerCancel: (_) => _tracker = null,
      child: body,
    );
  }
}

/// The tablet peek: as many rows as fit the height it is given after
/// [topGap] (no cap when [maxRows] is null), at least [minRows] (the parent
/// guarantees the room for them); nothing when that is 0, i.e. when not even
/// the header fits. Without a bounded height it shows [maxRows], else
/// [minRows]. Never scales the controls, it only takes what they leave.
class NowPlayingUpNextFit extends StatelessWidget {
  const new({
    super.key,
    this.maxRows,
    this.minRows = 0,
    required this.onOpenQueue,
    required this.swipeOpens,
    this.topGap = 0,
  });

  final int? maxRows;
  final int minRows;
  final VoidCallback onOpenQueue;
  final bool swipeOpens;
  final double topGap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final rowHeight = nowPlayingUpNextRowHeight(context);
      final cap = maxRows;
      final fit = c.hasBoundedHeight
          ? ((c.maxHeight - topGap - nowPlayingUpNextPeekHeight(context, 0)) /
                    rowHeight)
                .floor()
          : cap ?? minRows;
      final rows = math.max(minRows, cap == null ? fit : math.min(cap, fit));
      if (rows <= 0) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(top: topGap),
        child: NowPlayingUpNextPeek(
          rows: rows,
          onOpenQueue: onOpenQueue,
          swipeOpens: swipeOpens,
          reserveRows: cap == null ? minRows : null,
        ),
      );
    },
  );
}

/// Stack form of the tablet layout: cover, controls, then the peek. The
/// controls keep their size and the cover its priority up to [cover]; the peek
/// takes the rest, never less than [minPeek] (two rows) and never taking the
/// cover under [NowPlayingPhoneLayout.artFloorMin] unless [minPeek] itself
/// needs that room (then the cover gets what remains, at least 0).
///
/// [coverWidth] widens the cover's slot (not its height) while lyrics replace
/// the cover, so they get the column; nothing below it moves.
class NowPlayingUpNextStackDelegate extends MultiChildLayoutDelegate {
  NowPlayingUpNextStackDelegate({
    required this.cover,
    required this.gap,
    this.minPeek = 0,
    this.coverWidth,
  });

  static const coverId = #cover;
  static const controlsId = #controls;
  static const peekId = #peek;

  final double cover;
  final double gap;
  final double minPeek;
  final double? coverWidth;

  @override
  void performLayout(Size size) {
    final controls = layoutChild(
      controlsId,
      BoxConstraints.loose(
        Size(
          size.width,
          math.max(0, size.height - gap - NowPlayingPhoneLayout.artFloorMin),
        ),
      ),
    );
    final left = size.height - gap - controls.height;
    // The peek's slot is tight: the cover and controls are placed from it, not
    // from the list drawn in it (a short queue ends the list sooner and
    // leaves them where they are). The peek child aligns itself to the top.
    final slot = math.max(
      minPeek,
      math.min(left - cover, left - NowPlayingPhoneLayout.artFloorMin),
    );
    final peek = layoutChild(
      peekId,
      BoxConstraints(maxWidth: size.width, minHeight: slot, maxHeight: slot),
    );
    final art = math.max(0.0, math.min(cover, left - peek.height));
    final coverW = math.min(coverWidth ?? art, size.width);
    layoutChild(coverId, BoxConstraints.tight(Size(coverW, art)));
    var y = (size.height - (art + gap + controls.height + peek.height)) / 2;
    positionChild(coverId, Offset((size.width - coverW) / 2, y));
    y += art + gap;
    positionChild(controlsId, Offset((size.width - controls.width) / 2, y));
    y += controls.height;
    positionChild(peekId, Offset((size.width - peek.width) / 2, y));
  }

  @override
  bool shouldRelayout(NowPlayingUpNextStackDelegate old) =>
      old.cover != cover ||
      old.gap != gap ||
      old.minPeek != minPeek ||
      old.coverWidth != coverWidth;
}
